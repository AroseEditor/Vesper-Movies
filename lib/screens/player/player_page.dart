import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/layout.dart';
import '../../core/nav.dart' show rootNavigatorKey;
import '../../core/logs/sub_log.dart';
import '../../core/theme.dart';
import '../../data/app_settings.dart';
import '../../data/playback/audio_focus.dart';
import '../../data/playback/decode_check.dart';
import '../../data/playback/seek_thumbs.dart';
import '../../data/anime/anilist.dart' show Anime, AniList;
import '../../data/sources/addons.dart';
import '../../data/sources/badges.dart';
import '../../data/sources/debrid/debrid.dart';
import '../../data/downloads/downloads.dart';
import '../../data/sources/torrents.dart';
import '../../data/usenet/usenet_engine.dart';
import '../../data/usenet/usenet_play.dart';
import '../../data/usenet/usenet_stats.dart' show UsenetDiagnostics, UsenetStartupTrace;
import '../../data/anime/anime_sources.dart';
import '../../data/anime/anime_tmdb.dart';
import '../../data/playback/intro_db.dart';
import '../../data/sources/film_sources/film_sources.dart';
import '../../data/sources/film_sources/source_settings.dart';
import '../../data/live_tv/iptv_playback.dart' show IptvPlayback;
import '../../data/playback/outside_play.dart';
import '../../data/playback/playback_failure.dart';
import '../../data/playback/playback_report.dart';
import '../../data/playback/player_engine.dart';
import '../../data/sources/sources.dart';
import '../../data/playback/stream_proxy.dart';
import '../../mpv/mpv.dart' as pz;
import '../../mpv/support/relay_log.dart';
import '../../data/playback/watch_progress.dart';
import '../../data/trackers/media_ref.dart';
import '../../data/trackers/tracker_hub.dart';
import '../../data/subtitles/auto_sync.dart';
import '../../data/subtitles/mkv_subtitle_index.dart';
import '../../data/subtitles/sound_listener.dart';
import '../../data/subtitles/sound_sync.dart';
import '../../data/subtitles/subtitle_style.dart';
import '../../data/subtitles/subtitles.dart' as sub;
import '../../data/subtitles/opening_line.dart';
import '../../data/subtitles/sync_memory.dart';
import '../../data/subtitles/whisper_sync.dart';
import '../../data/subtitles/word_sync.dart';
import '../../data/catalog/meta_addons.dart';
import '../../data/catalog/tmdb.dart' hide Video;
import '../../data/discord/discord_status.dart';
import '../../widgets/common.dart';
import '../../widgets/dialogs/p2p_consent.dart';
import '../../widgets/hero_carousel.dart' show screenDecodeWidth;
import '../shell/shell.dart' show WindowBar;
import '../../dpad/dpad_picture.dart';
import '../../dpad/dpad_root.dart' show backBindings;
import '../../dpad/dpad_traversal.dart';
import '../../dpad/focusable_wrapper.dart';
import '../../dpad/input_mode_tracker.dart';
import 'player_chrome.dart';
import 'player_episodes.dart';
import 'content_warning_overlay.dart';
import '../../data/sources/last_source.dart';
import '../../data/catalog/content_warning.dart';
import '../../data/catalog/title_facts.dart';
import '../../data/sources/regions.dart';
import 'player_info.dart';
import 'player_menus.dart';
import 'caption_overlay.dart';
import 'picture_shape.dart';
import 'seek_burst.dart';
import 'sources_page.dart';
import 'volume_slider.dart';
import '../../media_servers/media_servers.dart' show serverError;
import 'subtitle_sync_panel.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/nav_sections.dart';

class PlayerEpisode {
  const PlayerEpisode({required this.season, required this.number, this.name, this.runtime});
  final int season;
  final int number;
  final String? name;
  final int? runtime;

  String get code => '${season == 0 ? '' : 'S${season.toString().padLeft(2, '0')}'}E${number.toString().padLeft(2, '0')}';
}

Future<void> openPlayer(BuildContext context, Media media, {PlayerEpisode? episode, int? runtime, bool again = false}) async {
  if (media.anime) {
    final Anime a;
    try {
      a = await AniList.details(media.id);
    } catch (_) {
      if (context.mounted) {
        showToast(context, const Text("Couldn't reach AniList", style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      }
      return;
    }
    if (!context.mounted) return;
    return openAnimePlayer(context, a, episode: episode?.number ?? 1, again: again);
  }
  if (media.isAddon && episode == null) {
    final part = await MetaAddons.partToPlay(media, (p) => WatchProgress.find(p)?.finished ?? false);
    if (!context.mounted) return;
    if (part != null) media = part;
  }
  if (media.isAddon && !media.tmdbKnown && AppSettings.streamingMode.value) {
    Media? twin;
    var unreachable = false;
    try {
      twin = await MetaAddons.twin(media);
    } catch (_) {
      unreachable = true;
    }
    if (!context.mounted) return;
    if (twin == null || !twin.tmdbKnown) {
      final why = unreachable ? "Couldn't reach TMDB to find ${media.title}" : "${media.title} isn't on TMDB";
      return openSources(context, media, episode: episode, runtime: runtime, notice: '$why, so it plays from your addons');
    }
    media = twin;
  }
  if (!AppSettings.streamingMode.value) return openSources(context, media, episode: episode, runtime: runtime, again: again ? LastSource.of(media) : null);
  await Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
    transitionDuration: const Duration(milliseconds: 360),
    reverseTransitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (_, _, _) => PlayerPage(media: media, episode: episode, runtime: runtime),
    transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
  ));
}

Future<void> openAnimePlayer(BuildContext context, Anime a, {int episode = 1, int? episodes, Map<int, String> names = const {}, bool again = false}) {
  final ep = a.isMovie ? null : PlayerEpisode(season: 0, number: episode, name: names[episode]);
  if (!AppSettings.streamingMode.value) {
    return openSources(
      context,
      a.media,
      episode: ep,
      runtime: a.duration,
      anime: AnimeTarget(a, episodes: episodes ?? a.aired ?? a.episodes, names: names),
      again: again ? LastSource.of(a.media) : null,
    );
  }
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
    transitionDuration: const Duration(milliseconds: 360),
    reverseTransitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (_, _, _) => PlayerPage(
      media: a.media,
      episode: ep,
      runtime: a.duration,
      anime: AnimeTarget(a, episodes: episodes ?? a.aired ?? a.episodes, names: names),
    ),
    transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
  ));
}

bool get _playsBest => AppSettings.autoplayBest.value && Addons.streamAddons.isNotEmpty;

typedef _Tab = MenuTab;
typedef _Srv = SourceState;





const _speeds = [.5, .75, 1.0, 1.25, 1.5, 2.0];
const _moreSpeeds = [.25, 1.75, 2.5, 3.0, 4.0, 8.0];

String _speedLabel(double s) => s == 1 ? 'Normal' : '${s == s.roundToDouble() ? s.toInt() : s}×';

class PlayerPage extends StatefulWidget {
  @visibleForTesting
  static bool? debugTouch;

  @visibleForTesting
  static bool? debugStarted;

  const PlayerPage({
    super.key,
    required this.media,
    this.episode,
    this.runtime,
    this.embedded = false,
    this.expanded = false,
    this.onExpand,
    this.anime,
    this.pick,
    this.server,
    this.mini = false,
    this.onMinimize,
    this.onRestore,
    this.onClose,
  }) : _session = null;

  PlayerPage._resume(MiniSession session)
    : media = session.page.media,
      episode = session.page.episode,
      runtime = session.page.runtime,
      embedded = false,
      expanded = false,
      onExpand = null,
      anime = session.page.anime,
      pick = session.page.pick,
      server = session.page.server,
      mini = false,
      onMinimize = null,
      onRestore = null,
      onClose = null,
      _session = session;

  final Media media;
  final MiniSession? _session;

  final bool mini;

  final VoidCallback? onMinimize;
  final VoidCallback? onRestore;
  final VoidCallback? onClose;

  final OutsidePlayback? server;

  final AddonPick? pick;

  final AnimeTarget? anime;
  final PlayerEpisode? episode;

  final bool embedded;

  final bool expanded;

  final VoidCallback? onExpand;

  final int? runtime;

  @override
  State<PlayerPage> createState() => _PlayerHostState();
}

class MiniSession {
  MiniSession._(this.page);
  final PlayerPage page;
  final _key = GlobalKey();

  String get title => page.media.title;

  Widget view({required bool mini, VoidCallback? onMinimize}) =>
      _PlayerView(page, key: _key, mini: mini, onMinimize: onMinimize, onRestore: MiniPlayer.restore, onClose: MiniPlayer.close);
}

class MiniPlayer {
  static final session = ValueNotifier<MiniSession?>(null);
  static final room = ValueNotifier<bool>(false);

  static void minimize(MiniSession s) {
    room.value = false;
    session.value = s;
  }

  static void restore() {
    final s = session.value, nav = rootNavigatorKey.currentState;
    if (s == null || nav == null) return;
    session.value = null;
    nav.push(PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      reverseTransitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (_, _, _) => PlayerPage._resume(s),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  static void close() {
    session.value = null;
    room.value = false;
  }
}

class _PlayerHostState extends State<PlayerPage> {
  late final MiniSession _session = widget._session ?? MiniSession._(widget);
  bool _left = false;

  @override
  void initState() {
    super.initState();
    if (widget.embedded) return;
    final other = MiniPlayer.session.value;
    if ((other != null && !identical(other, _session)) || MiniPlayer.room.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (other != null && identical(MiniPlayer.session.value, other)) MiniPlayer.session.value = null;
        MiniPlayer.room.value = false;
      });
    }
  }

  void _minimize() {
    final nav = Navigator.of(context), route = ModalRoute.of(context);
    _left = true;
    MiniPlayer.minimize(_session);
    if (route == null || route.isCurrent) {
      nav.pop();
    } else {
      nav.removeRoute(route);
    }
    nav.popUntil((r) => r.settings.name != SourcesPage.route);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget;
    if (p.embedded) return _PlayerView(p, mini: p.mini, onMinimize: p.onMinimize, onRestore: p.onRestore, onClose: p.onClose);
    return ValueListenableBuilder<MiniSession?>(
      valueListenable: MiniPlayer.session,
      builder: (context, mini, _) => _left || identical(mini, _session) ? const SizedBox.shrink() : _session.view(mini: false, onMinimize: playersCanMinimize ? _minimize : null),
    );
  }
}

class _PlayerView extends StatefulWidget {
  _PlayerView(PlayerPage p, {super.key, required this.mini, this.onMinimize, this.onRestore, this.onClose})
    : media = p.media,
      episode = p.episode,
      runtime = p.runtime,
      embedded = p.embedded,
      expanded = p.expanded,
      onExpand = p.onExpand,
      anime = p.anime,
      pick = p.pick,
      server = p.server;

  final Media media;
  final PlayerEpisode? episode;
  final int? runtime;
  final bool embedded;
  final bool expanded;
  final VoidCallback? onExpand;
  final AnimeTarget? anime;
  final AddonPick? pick;
  final OutsidePlayback? server;
  final bool mini;
  final VoidCallback? onMinimize;
  final VoidCallback? onRestore;
  final VoidCallback? onClose;

  @override
  State<_PlayerView> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<_PlayerView> with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused || defaultTargetPlatform != TargetPlatform.android) return;
    if (pz.Pip.active.value || widget.embedded || !_playing) return;
    unawaited(_player.pause());
  }

  late final Future<String?> _logo = widget.server != null
      ? Future.value(widget.server!.logo)
      : widget.anime != null
      ? Future.value()
      : widget.media.isAddon
      ? HomeFeed.instance.logo(widget.media)
      : Tmdb.logo(widget.media).catchError((Object _) => null);
  late PlayerEpisode? _ep = widget.episode;
  late final EpisodeStore? _store = widget.server != null
      ? widget.server!.episodes
      : widget.episode == null || !widget.media.isTv
      ? null
      : (widget.anime != null ? AnimeEpisodeStore(widget.anime!.anime) : EpisodeStore(widget.media));
  bool _episodes = false;
  EpisodeInfo? _upNext;
  EpisodeInfo? _nextInfo;
  bool _upNextDismissed = false;
  bool _endDismissed = false;
  bool _atEnd = false;
  bool _upNextAtEnd = false;

  bool get _autoNext => AppSettings.autoNext.value && _sleepMinutes != -1;

  late final _player = pz.Player(useExoPlayer: PlayerEngine.forFullScreen && !widget.embedded && !widget.mini);

  late final bool _media3 = _player.playerType == 'exoplayer';

  late final bool _tvPlayer = _player.playerType == 'webos' || _player.playerType == 'tizen';

  late final bool _notMpv = _media3 || _tvPlayer;
  final _videoKey = GlobalKey();
  final _subs = <StreamSubscription<Object?>>[];
  final _position = ValueNotifier(Duration.zero);
  final _duration = ValueNotifier(Duration.zero);
  bool _buffering = true;
  bool _started = false;

  ContentWarning? _warning;
  bool _warningUp = false;
  String? _warnedFor;
  Timer? _warningTimer;
  bool _playing = false;
  String? _error;

  List<StreamSource> _sources = [];
  bool _loadingSources = true;
  List<Segment> _segments = const [];
  Segment? _segNow;
  final _segDismissed = <Segment>{};
  SeekThumbTrack? _thumbs;
  DateTime _savedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Duration? _resumeAt;
  FilmSession? _session;
  FilmLink? _playingLink;
  FilmLink? _wanted;
  bool _allAtOnce = false;
  final _serverState = <String, _Srv>{};
  bool _userPicked = false;
  late AddonPick? _pick = widget.pick;
  bool _sourcesOverlay = false;
  final _buffered = ValueNotifier(Duration.zero);
  List<PlayerChapter> _chapters = const [];
  Duration? _resumeOverride;
  List<sub.SubtitleTrack> _addonSubs = const [];
  List<sub.SubtitleTrack> _siteSubs = const [];
  int? _siteSubsFor;
  String? _torrent;

  UsenetSession? _usenet;
  UsenetFallback? _usenetFallback;
  bool _usenetGoesOn = false;
  bool _usenetFrame = false;
  UsenetStartupTrace? _usenetTrace;
  bool _usenetTrying = false;
  String? _torrentNote;
  String? _loadNote;
  Timer? _torrentTimer;
  List<sub.SubtitleTrack> _subtitleTracks = [];
  List<sub.SubtitleTrack> _builtIn = const [];
  String? _embeddedSid;
  bool _subsChosen = false;
  Timer? _scanTimer;
  sub.SubtitleTrack? _activeSubTrack;
  sub.SubtitleTrack? _secondarySubTrack;
  String? _secondarySubPath;

  bool _chrome = true;
  bool _typing = false;
  late final _picture = DpadPicture(
    debugLabel: 'player',
    ownsKey: (key) => key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight,
    onChanged: () {
      if (mounted) setState(() {});
    },
    onKeyOnControls: () {
      if (mounted && _chrome) _poke();
    },
  );
  FocusNode get _keys => _picture.node;

  final _panelRegion = DpadRegionNode(debugLabel: 'player menu');
  final _syncRegion = DpadRegionNode(debugLabel: 'subtitle sync');
  final _episodesRegion = DpadRegionNode(debugLabel: 'episodes');
  final _sourcesRegion = DpadRegionNode(debugLabel: 'other sources');

  DpadRegionNode? get _openMenu => _sourcesOverlay ? _sourcesRegion : (_panel ? _panelRegion : (_sync ? _syncRegion : (_episodes ? _episodesRegion : null)));

  void _focusPicture() {
    if (!_tile) _picture.toPicture();
  }

  final _tileNode = FocusNode(debugLabel: 'room player tile');
  bool get _tile => widget.embedded && !widget.expanded && !widget.mini;
  bool get _tileHeld => _tile && DpadPicture.dpad && _keys.hasFocus && !_keys.hasPrimaryFocus;

  void _enterControls() {
    if (_locked) return;
    _poke();
    _picture.toControls(shown: () => mounted && _chromeUp);
  }

  void _okOnPicture() {
    if (_openMenu == null && !_locked) {
      final next = _upNext;
      if (next != null) return _goTo(next, next: true);
      if (_segNow != null) return _skipSegment();
    }
    _enterControls();
  }

  void _backKey() {
    if (!_locked && _chrome && _picture.backToPicture(shown: PlayerPage.debugStarted ?? (_started && _error == null))) {
      _hide?.cancel();
      setState(() => _chrome = false);
      return;
    }
    _back();
  }

  static final _deviceTouch = !kIsWeb && (Platform.isAndroid || Platform.isIOS) && !PlatformDetector.isTV();
  static bool get _touch => PlayerPage.debugTouch ?? _deviceTouch;
  bool _locked = false;
  bool _lockHint = false;
  Timer? _lockTimer;
  String? _hud;
  double _hudValue = 0;
  Timer? _hudTimer;
  double? _brightness;
  bool _brightnessChanged = false;
  bool _dragBrightness = false;
  double _swipeLevel = 0;
  bool _panel = false;
  bool _sync = false;
  double _subOffset = 0;
  bool _fullscreen = false;
  _Tab _tab = _Tab.sources;
  Timer? _hide;
  Timer? _noteTimer;
  String? _note;

  int _source = 1;
  List<StreamVariant> _variants = const [];
  int? _variant;
  String _playUrl = '';
  int _videoW = 0, _videoH = 0;

  late final _effects = pz.PictureEffects(_player);
  late final _display = pz.DisplayMatch(_player);
  int _zoom = 100;
  int _audioDelayMs = 0;


  PictureShape _shape = PictureShape.remembered(AppSettings.pictureShape.value);

  final _shapeSent = <String, String>{};
  Size? _shapeBox;

  bool _turned = false;
  int? _sleepMinutes;
  DateTime? _sleepAt;
  Timer? _sleepTimer;
  bool _pipOk = false;
  List<pz.ExternalPlayer> _externals = const [];
  bool _displayTried = false;
  bool _panelOverDock = false;
  bool _subsLoading = true;
  List<pz.AudioTrack> _audioTracks = const [];
  pz.AudioTrack? _audioNow;
  List<SyncCue> _cues = const [];
  List<Span>? _syncFile;
  int _syncRun = 0;
  SyncMap? _syncMap;
  bool _syncSaid = false;
  String? _indexFor;
  AutoSync? _autoSync;
  String? _autoSyncSid;
  String? _autoSyncUrl;
  int _autoSyncLooked = 0;
  bool _autoSyncBusy = false;
  double? _autoOffset;
  String? _autoOffsetFor;
  pz.Media? _lastOpened;
  String? _earFor;
  bool _earAtWork = false;
  String? _earGaveWayFor;
  final _ear = SoundListener();
  Future<WhisperEngine?>? _whisper;
  Timer? _checkTimer;
  String _syncBy = '';
  int _syncPlaces = 0;
  double _syncAgreed = 0;
  (double, double)? _syncDoubt;
  String? _syncStatus;
  bool _syncDone = false;
  double _beforeSync = 0;
  String _subtitle =AppSettings.subtitlesEnabled ? AppSettings.subtitleLanguage.value : 'Off';
  double _speed = 1;
  double _volume = playersHaveVolume ? 80 : 100;

  final _subFailed = <String>{};
  Timer? _swapTimer;
  Timer? _startTimer;
  Timer? _audiosTimer;
  (StreamSource, int)? _watched;

  String? _ownLanguage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _picture.attach();
    AppSettings.videoBrightness.addListener(_pictureBrightnessChanged);
    TitleFacts.language(widget.media).then((l) {
      if (mounted && l != null) setState(() => _ownLanguage = l);
    });
    if (!widget.mini) {
      ContentWarning.of(widget.media).then((w) {
        if (!mounted || w == null) return;
        _warning = w;
        if (_started) _showWarning();
      });
    }
    SubLog.line('==== player opened: ${widget.media.title}${widget.media.isTv ? ' (show)' : ''}');
    if (SubLog.enabled) unawaited(_player.setLogLevel('info').catchError((Object _) {}));
    _poke();
    _scheduleUpNext();
    _subs
      ..add(_player.streams.playing.listen((v) {
        if (_pipOk) unawaited(pz.Pip.setAutoReady(v && !widget.mini, width: _videoW > 0 ? _videoW : 16, height: _videoH > 0 ? _videoH : 9));
        if (mounted) setState(() => _playing = v);
        if (!v) _saveProgress();
        if (v) _track(playing: true);
        if (v) _discord();
      }))
      ..add(_player.streams.buffering.listen((v) {
        if (!mounted) return;
        setState(() => _buffering = v);
        if (v && _earAtWork && _started && !_reopening && DateTime.now().difference(_seekAt) > const Duration(seconds: 3)) _earGivesWay();
        if (v && _reportFrame && !_reopening && DateTime.now().difference(_seekAt) > const Duration(seconds: 3)) _editReport((r) => r.withRebuffer());
        _swapTimer?.cancel();
        if (v && !_reopening && AppSettings.autoSourceSwap.value && _started && _playing) {
          final id = _loadId;
          _swapTimer = Timer(const Duration(seconds: 20), () {
            if (!mounted || id != _loadId || !_buffering || _reopening || !_playing) return;
            _autoSwapFromStall(id);
          });
        }
      }))
      ..add(_player.streams.position.listen((p) {
        if (_reopening) return;
        p += _offsetDur;
        final target = _seekTarget;
        if (target != null) {
          final landed = (p - target).abs() < const Duration(milliseconds: 1500);
          if (!landed && DateTime.now().difference(_seekAt) < const Duration(seconds: 15)) return;
          _seekTarget = null;
          _position.value = p;
          _discord();
        }
        final secs = p.inMilliseconds / 1000;
        _autoSync?.position(secs);
        _applySyncMap(secs);
        if (_veil && !_buffering && mounted) setState(() => _veil = false);
        if ((p - _position.value).abs() >= const Duration(milliseconds: 200)) _position.value = p;
        _checkUpNext(p);
        _checkSegment(p);
        if (DateTime.now().difference(_savedAt) > const Duration(seconds: 10)) _saveProgress();
        if (!_started && !_buffering && p > Duration.zero && mounted) {
          setState(() => _started = true);
          _discord();
          _showWarning();
          final pick = _pick;
          if (pick != null) LastSource.remember(widget.media, pick.stream, season: _ep?.season, episode: _ep?.number);
        }
      }))
      ..add(_player.streams.duration.listen((d) {
        if (!_reopening && d > Duration.zero) _duration.value = d + _offsetDur;
      }))
      ..add(_player.videoSize.listen(_onVideoSize))
      ..add(_player.streams.completed.listen((done) {
        if (done && _sleepMinutes == -1) _sleepNow();
        _atEnd = done;
        if (done) _checkUpNext(_position.value);
      }))
      ..add(_player.streams.buffer.listen((b) => _buffered.value = b + _offsetDur))
      ..add(_player.streams.tracks.listen((t) {
        final audio = t.audio.where((a) => a.id != 'auto' && a.id != 'no').toList();
        if (mounted) setState(() => _audioTracks = audio);
        _audioByLanguage(audio);
        _scanTimer?.cancel();
        _scanTimer = Timer(const Duration(milliseconds: 300), _scanEmbedded);
        if (_subPath != null || _embeddedSid != null || _media3) {
          _subCheckTimer?.cancel();
          _subCheckTimer = Timer(const Duration(milliseconds: 700), () => _checkSubs('tracks changed'));
        }
      }))
      ..add(_player.streams.track.listen((t) { if (mounted) setState(() => _audioNow = t.audio); }))
      ..add(_player.streams.log.listen(_mpvLog))
      ..add(_player.streams.log.listen(_watchForDroppedPart))
      ..add(_player.streams.log.listen(_watchForBusyServer))
      ..add(_player.streams.playbackRestart.listen((_) {
        _seekBurst.landed();
        _frozen.frame();
        _reportFirstFrame();
        _usenetFirstFrame();
      }))
      ..add(_player.streams.fileLoaded.listen((_) => unawaited(_applyShape(fresh: true))))
      ..add(_player.streams.fileLoadFailed.listen((_) => _gaveUp = true))
      ..add(_player.streams.error.listen(_onPlayerError))
      ..add(_player.secondaryLines.listen(_autoSyncHeard))
      ;
    if (_media3) {
      _subs
        ..add(_player.streams.fileLoaded.listen((_) => unawaited(_applySubtitleStyle())))
        ..add(_player.streams.playbackRestart.listen((_) => unawaited(_readVideoSize())))
        ..add(_player.streams.backendSwitched.listen((_) => _handedToMpv()));
      unawaited(_player.setAllowMpvFallback(PlayerEngine.handOver));
    }
    {
      final mpv = _player;
      final ownBudget = defaultTargetPlatform == TargetPlatform.android;
      for (final (k, v) in [
        ('cache', 'yes'),
        ('cache-secs', '180'),
        ('demuxer-readahead-secs', '180'),
        if (!ownBudget) ('demuxer-max-bytes', '400MiB'),
        if (!ownBudget) ('demuxer-max-back-bytes', '128MiB'),
        ('demuxer-seekable-cache', 'yes'),
        if (ownBudget) ('cache-pause-wait', '5'),
      ]) {
        unawaited(mpv.setProperty(k, v));
      }
    }
    unawaited(_applySubtitleStyle());
    for (final setting in _subtitleSettings) {
      setting.addListener(_subtitleStyleChanged);
    }
    unawaited(_applySound());
    unawaited(_applyPicture());
    for (final setting in _soundSettings) {
      setting.addListener(_soundChanged);
    }
    for (final setting in _pictureSettings) {
      setting.addListener(_pictureChanged);
    }
    AppSettings.autoSyncSubtitles.addListener(_autoSyncSetting);
    pz.Pip.active.addListener(_pipChanged);
    pz.Pip.isSupported().then((ok) {
      if (mounted && ok && !widget.embedded) setState(() => _pipOk = true);
    });
    pz.ExternalPlayer.available().then((list) {
      if (mounted) setState(() => _externals = list);
    });
    FocusManager.instance.addListener(_onFocusChange);
    unawaited(_player.setVolume(_volume));
    if (_touch) {
      ScreenBrightness.instance.application.then<void>((b) => _brightness = b, onError: (Object _) {});
    }
    _openSideways();
    _loadAndPlay();
    final ep = _ep;
    if (_store != null && ep != null && ep.name == null) {
      _store.season(ep.season).then((eps) {
        final hit = eps.where((x) => x.number == ep.number).firstOrNull;
        if (mounted && hit != null && _ep == ep) setState(() => _ep = hit.toPlayer());
      }, onError: (Object _) {});
    }
  }

  @override
  void didUpdateWidget(_PlayerView old) {
    super.didUpdateWidget(old);
    if (widget.expanded && !old.expanded) _keys.requestFocus();
    if (!widget.expanded && old.expanded && widget.embedded && !widget.mini && DpadPicture.dpad && _keys.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tile) _tileNode.requestFocus();
      });
    }
    if (widget.embedded && !widget.mini && old.expanded != widget.expanded) {
      if (widget.expanded) {
        _openSideways();
      } else {
        _letGoOfTurn();
      }
    }
    if (old.mini != widget.mini) {
      unawaited(_applyShape());
      if (widget.mini) {
        _letGoOfTurn();
      } else {
        _openSideways();
      }
      if (_pipOk) unawaited(pz.Pip.setAutoReady(_playing && !widget.mini, width: _videoW > 0 ? _videoW : 16, height: _videoH > 0 ? _videoH : 9));
      if (!widget.mini) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _poke();
          if (!widget.embedded || widget.expanded) _keys.requestFocus();
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppSettings.videoBrightness.removeListener(_pictureBrightnessChanged);
    _warningTimer?.cancel();
    _subCheckTimer?.cancel();
    _audiosTimer?.cancel();
    _syncTimer?.cancel();
    SubLog.line('==== player closed');
    _letGoOfTurn();
    if (_report.value case final r?) unawaited(PlaybackReport.keep(r.closed(_reportClock.elapsedMilliseconds)));
    for (final setting in _subtitleSettings) {
      setting.removeListener(_subtitleStyleChanged);
    }
    for (final setting in _soundSettings) {
      setting.removeListener(_soundChanged);
    }
    for (final setting in _pictureSettings) {
      setting.removeListener(_pictureChanged);
    }
    AppSettings.autoSyncSubtitles.removeListener(_autoSyncSetting);
    pz.Pip.active.removeListener(_pipChanged);
    if (_pipOk) unawaited(pz.Pip.setAutoReady(false));
    if (pz.Pip.active.value) unawaited(pz.Pip.exit());
    _sleepTimer?.cancel();
    _tapSkipTimer?.cancel();
    _ear.stop();
    _checkTimer?.cancel();
    unawaited(_whisper?.then((w) => w?.close()));
    unawaited(_display.restore());
    _scanTimer?.cancel();
    _saveProgress();
    if (widget.server case final s?) unawaited(s.close());
    TrackerHub.playerClosed(this);
    _torrentTimer?.cancel();
    if (_torrent != null) unawaited(Torrents.release(_torrent!));
    _releaseUsenet();
    _hide?.cancel();
    _noteTimer?.cancel();
    _reopenTimer?.cancel();
    _seekBurst.cancel();
    _frozen.stop();
    _startTimer?.cancel();
    _swapTimer?.cancel();
    FocusManager.instance.removeListener(_onFocusChange);
    _picture.dispose();
    _thumbs?.dispose();
    _thumbs = null;
    _tileNode.dispose();
    _panelRegion.dispose();
    _syncRegion.dispose();
    _episodesRegion.dispose();
    _sourcesRegion.dispose();
    _lockTimer?.cancel();
    _hudTimer?.cancel();
    if (_brightnessChanged) ScreenBrightness.instance.resetApplicationScreenBrightness().catchError((Object _) {});
    for (final s in _subs) {
      s.cancel();
    }
    if (_fullscreen && isDesktopNative) windowManager.setFullScreen(false);
    AudioFocus.release(this);
    _player.dispose();
    DiscordStatus.video.hide(this);
    _position.dispose();
    _duration.dispose();
    _buffered.dispose();
    super.dispose();
  }

  void _onVideoSize((int, int) s) {
    if (!mounted || (s.$1 == _videoW && s.$2 == _videoH)) return;
    final first = _videoW == 0 && s.$1 > 0;
    setState(() {
      _videoW = s.$1;
      _videoH = s.$2;
    });
    if (s.$1 > 0) unawaited(_applyPicture());
    if (first) unawaited(_maybeMatchDisplay());
  }

  Future<void> _readVideoSize() async {
    try {
      final w = double.tryParse(await _player.getProperty('dwidth') ?? '')?.round() ?? 0;
      final h = double.tryParse(await _player.getProperty('dheight') ?? '')?.round() ?? 0;
      if (w > 0 && h > 0) _onVideoSize((w, h));
    } catch (_) {}
  }

  void _handedToMpv() {
    if (!mounted) return;
    final why = _player.handOver;
    SubLog.line('Media3 handed this video to mpv (${why?.kind ?? '?'}: ${why?.reason ?? ''})');
    final facts = _player.handOverFacts ?? const <String, Object?>{};
    _reportFrame = false;
    _editReport(
      (r) => r
          .withMedia3((facts['stats'] as Map?)?.cast<String, Object?>() ?? const {})
          .withHandOver(kind: why?.kind ?? 'error', reason: why?.reason ?? '', detail: facts['detail'] as String? ?? '', afterMs: facts['afterMs'] as int? ?? _reportClock.elapsedMilliseconds),
    );
    _switch(PlayerEngine.handOverNote(why), () {}, hold: const Duration(seconds: 5));
    final watched = _watched;
    if (watched != null && (_startTimer?.isActive ?? false)) _watchStart(watched.$1, watched.$2);
    final t = _activeSubTrack;
    if (t != null && _isBuiltIn(t.url)) {
      _embeddedSid = null;
      _rePick = (t.lang, t.release);
    }
    final url = _playUrl;
    if (_sources.isNotEmpty && _sources[_source].hls) {
      final src = _sources[_source];
      if (src.qualities.isEmpty && _variant == null && _variants.isNotEmpty && url == src.url) {
        unawaited(_narrowForMpv(src));
        return;
      }
      StreamProxy.instance.fragmentedStart(url, 0).then((start) {
        if (mounted && url == _playUrl && start != null) _fragmented = true;
      }, onError: (Object _) {});
    }
  }

  Future<void> _narrowForMpv(StreamSource src) async {
    final pick = (AppSettings.preferredQuality.value == 'best' ? null : _preferredPick(_variants)) ?? _mpvStart(_variants);
    final at = _position.value;
    final url = StreamProxy.narrow(src.url, _variants[pick].url);
    setState(() => _variant = pick);
    _playUrl = url;
    final proxy = StreamProxy.instance;
    final frag = await proxy.fragmentedStart(url, 0).then((s) => s != null, onError: (Object _) => false);
    final tl = frag ? await proxy.timeline(url).catchError((Object _) => null) : null;
    if (!mounted || url != _playUrl || src != _sources[_source]) return;
    _timeline = tl;
    _fragmented = frag && tl == null;
    _holdAt(at);
    final watched = _watched;
    final watching = watched != null && (_startTimer?.isActive ?? false);
    final reopen = _reopenAt(at);
    if (watching) _watchStart(watched.$1, _openSeq);
    await reopen;
  }

  (String, String)? _rePick;

  int _loadId = 0;
  final _subCache = <String, String>{};

  bool _fragmented = false;

  bool get _nativeHlsSeek => _notMpv && !_player.mpvCore;
  String? _timeline;
  double _offset = 0;
  int _reopens = 0;
  bool get _reopening => _reopens > 0;
  bool _veil = false;
  Timer? _reopenTimer;
  Duration get _offsetDur => Duration(milliseconds: (_offset * 1000).round());

  Duration? _seekTarget;
  DateTime _seekAt = DateTime.now();

  void _holdAt(Duration t) {
    _seekTarget = t;
    _seekAt = DateTime.now();
    _position.value = t;
  }

  void _seek(Duration to) {
    _seekTo(to);
  }

  void _seekTo(Duration to) {
    final end = _duration.value;
    if (end <= Duration.zero || _sources.isEmpty) return;
    final t = to < Duration.zero ? Duration.zero : (to > end ? end : to);
    _holdAt(t);
    _poke();
    _seekBurst.request(t);
  }

  late final _seekBurst = SeekBurst(_engineSeek);
  late final _frozen = FrozenPictureWatch(stuckNow: _pictureStuck, reseek: _engineSeek, reopen: (at) => unawaited(_reopenHere(at)));

  void _engineSeek(Duration t) {
    if (!mounted || _sources.isEmpty) return;
    _frozen.sent(t);
    StreamProxy.instance.seeked();
    if (_subPath != null || _embeddedSid != null) SubLog.line('SEEK to ${_secs(t)} (${_fragmented ? 'fMP4: may reopen' : 'plain seek'}) offset=$_offset');
    if (!_fragmented) {
      _player.seek(t);
      return;
    }
    _reopenTimer?.cancel();
    final seq = ++_seekSeq;
    _cached(t).then((hit) {
      if (!mounted || seq != _seekSeq) return;
      if (hit) {
        SubLog.line('  in cache: seek without reopening');
        _player.seek(t - _offsetDur);
        return;
      }
      _reopenTimer = Timer(const Duration(milliseconds: 220), () => _reopenAt(t));
    });
  }

  int _seekSeq = 0;

  Future<bool> _cached(Duration t) async {
    final mpv = _player;
    if (_reopening) return false;
    try {
      final state = json.decode(await mpv.getProperty('demuxer-cache-state') ?? '');
      final now = double.parse(await mpv.getProperty('time-pos') ?? '');
      final at = t.inMilliseconds / 1000 - _offset;
      for (final r in (state['seekable-ranges'] as List? ?? const [])) {
        final start = (r['start'] as num).toDouble();
        final end = (r['end'] as num).toDouble();
        if (now >= start && now <= end + 1 && at >= start + .5 && at <= end - 2) return true;
      }
    } catch (_) {}
    return false;
  }

  Future<void> _reopenAt(Duration t) async {
    final src = _sources[_source];
    final from = _playUrl;
    final secs = t.inMilliseconds / 1000;
    final id = _loadId;
    final seq = ++_openSeq;
    final proxy = StreamProxy.instance;
    var counted = false;
    try {
      final frag = _fragmented;
      final tl = _timeline;
      final start = frag ? await proxy.fragmentedStart(from, secs) ?? 0 : 0.0;
      final url = tl ?? (frag ? await proxy.wrap(from, from: secs) : await proxy.wrap(from));
      if (!mounted || id != _loadId || seq != _openSeq || src != _sources[_source] || from != _playUrl) return;
      final play = _playing;
      _reopens++;
      counted = true;
      setState(() => _veil = true);
      SubLog.line('REOPEN at ${secs.toStringAsFixed(2)}s: playlist starts at ${start.toStringAsFixed(3)}s (was offset $_offset)${tl != null ? ' timeline' : ''}');
      _offset = start;
      await _prepOpen();
      final into = Duration(milliseconds: ((secs - start) * 1000).round());
      await _open(pz.Media(url, start: frag ? (into > const Duration(milliseconds: 200) ? into : null) : t), play: play);
      if (tl != null) _watchTimeline(tl, seq);
    } catch (_) {
      if (mounted) setState(() => _veil = false);
    } finally {
      if (counted) _reopens--;
    }
  }

  bool _pictureStuck(Duration to) {
    if (!mounted || !_started || _reopening || !_playing || _buffering || _sources.isEmpty) return false;
    final at = _player.state.position + _offsetDur;
    if (at > to + const Duration(milliseconds: 1500)) return false;
    return _buffered.value >= to + const Duration(seconds: 2);
  }

  Future<void> _reopenHere(Duration at) async {
    final m = _lastOpened;
    if (!mounted || _sources.isEmpty || m == null) return;
    SubLog.line('the picture did not come back after a seek: opening it again at ${_secs(at)}');
    if (_fragmented || _timeline != null) return _reopenAt(at);
    _holdAt(at);
    _reopens++;
    try {
      await _prepOpen();
      await _open(m.copyWith(start: at));
    } catch (_) {
    } finally {
      _reopens--;
    }
  }

  void _watchTimeline(String tl, int seq) {
    late final StreamSubscription<pz.PlayerError> errors;
    late final Timer timer;
    void check() {
      timer.cancel();
      errors.cancel();
      if (!mounted || seq != _openSeq || _timeline != tl || _player.state.duration > Duration.zero) return;
      _timeline = null;
      _fragmented = true;
      _reopenAt(_position.value);
    }
    timer = Timer(const Duration(seconds: 12), check);
    errors = _player.streams.error.listen((_) => check());
  }

  int _openSeq = 0;
  String? _subPath;

  Future<void> _prepOpen() async {
    final mpv = _player;
    if (_subPath != null || _embeddedSid != null) {
      SubLog.line('PREP open: sub-delay=${(_subOffset - _offset).toStringAsFixed(3)} file=${_subPath == null ? '-' : _subPath!.split(Platform.pathSeparator).last} built-in=${_embeddedSid ?? '-'}');
    }
    await mpv.setProperty('sub-delay', (_subOffset - _offset).toStringAsFixed(3));
    if (_notMpv) return;
    await _mpvBrightness();
    final path = _subPath;
    if (path == null) {
      await mpv.command(['change-list', 'sub-files', 'clr', '']);
    } else {
      await mpv.setProperty('sub-files', path);
    }
    final lang = path == null ? null : RegExp(r'\.([a-z]{2,3})\.\w+$').firstMatch(path)?[1];
    if (lang != null) await mpv.setProperty('slang', lang);
    await mpv.setProperty('sid', _subPath != null ? 'auto' : (_embeddedSid ?? 'no'));
  }

  void _showWarning() {
    final ep = _ep;
    final key = ep == null ? '' : '${ep.season}/${ep.number}';
    if (_warning == null || !AppSettings.contentWarning.value || widget.mini || widget.embedded || _warnedFor == key) return;
    _warnedFor = key;
    setState(() => _warningUp = true);
    _warningTimer?.cancel();
    _warningTimer = Timer(const Duration(seconds: 7), () {
      if (mounted) setState(() => _warningUp = false);
    });
  }


  int get _pictureBrightness => AppSettings.videoBrightness.value.clamp(50, 200);

  void _pictureBrightnessChanged() {
    if (!mounted) return;
    if (_notMpv) {
      setState(() {});
    } else {
      unawaited(_mpvBrightness());
    }
  }

  Future<void> _mpvBrightness() async {
    final b = _pictureBrightness;
    final gamma = ((b - 100) * .5).round().clamp(-50, 50);
    final bright = b < 100 ? ((b - 100) * .2).round() : 0;
    try {
      await _player.setProperty('gamma', '$gamma');
      await _player.setProperty('brightness', '$bright');
    } catch (_) {}
  }

  void _stepBrightness(int by) {
    final b = by == 0 ? 100 : (_pictureBrightness + by).clamp(50, 200);
    AppSettings.videoBrightness.set(b);
    final note = b == 100
        ? 'Brightness: as it comes'
        : (_notMpv && b > 100 ? 'Brighter needs the mpv player (Settings > Playback)' : 'Brightness $b%');
    _switch(note, () {});
  }

  void _setAudioDelay(int ms) {
    final clamped = ms.clamp(-5000, 5000);
    setState(() => _audioDelayMs = clamped);
    unawaited(_player.setProperty('audio-delay', (clamped / 1000.0).toStringAsFixed(3)).catchError((Object _) {}));
    final sign = clamped > 0 ? '+' : '';
    _switch(clamped == 0 ? 'Audio sync: 0 ms' : 'Audio sync: $sign$clamped ms', () {});
  }

  Future<void> _takeSnapshot() async {
    if (_notMpv) return;
    try {
      final dir = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}vyse_snapshots');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final name = 'vyse_${DateTime.now().millisecondsSinceEpoch}.png';
      final path = '${dir.path}${Platform.pathSeparator}$name';
      await _player.command(['screenshot-to-file', path, 'subtitles']);
      if (!mounted) return;
      showToast(context, Text('Saved snapshot: $name', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.camera_alt_rounded);
    } catch (_) {
      if (!mounted) return;
      showToast(context, const Text('Snapshot failed on this video output', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
    }
  }

  bool _externalLaunched = false;

  Future<bool> _tryPreferredExternal(pz.Media m) async {
    final list = _externals.isNotEmpty ? _externals : await pz.ExternalPlayer.available();
    if (list.isEmpty) return false;
    final want = AppSettings.externalPlayerName.value.trim().toLowerCase();
    final chosen = want.isEmpty
        ? list.first
        : (list.where((p) => p.name.toLowerCase() == want).firstOrNull ?? list.first);
    final ep = _ep;
    final title = ep == null ? widget.media.title : '${widget.media.title} · ${ep.code}';
    final err = await chosen.open(m.uri, start: m.start ?? Duration.zero, title: title, headers: m.headers ?? const {});
    if (!mounted) return err == null;
    if (err == null) {
      _externalLaunched = true;
      showToast(context, Text('Playing in ${chosen.name} · Vesper Movies paused', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.open_in_new_rounded);
      return true;
    }
    showToast(context, Text(err, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
    return false;
  }

  Future<void> _open(pz.Media m, {bool play = true}) async {
    _lastOpened = m;
    if (play && AppSettings.preferExternalPlayer.value && !widget.embedded && !widget.mini && !_externalLaunched) {
      if (await _tryPreferredExternal(m)) {
        play = false;
      }
    }
    if (_media3) await _player.setProperty('vyse-lower-quality', _stepDownTarget() != null ? 'yes' : 'no');
    if (!_notMpv) return _player.open(m, play: play);
    final path = _subPath;
    await _player.open(m, play: play, externalSubtitles: path == null ? null : [_subFile(path)]);
    final now = _subPath;
    if (now != null && now != path && mounted) {
      await _player.addSubtitleFile(Uri.file(now).toString(), title: _activeSubTrack?.language, language: _activeSubTrack?.lang);
    }
  }

  pz.SubtitleTrack _subFile(String path) => pz.SubtitleTrack.uri(
    Uri.file(path).toString(),
    title: _activeSubTrack?.language,
    language: RegExp(r'\.([a-z]{2,3})\.\w+$').firstMatch(path)?[1],
    isDefault: true,
  );

  static bool _isBuiltIn(String url) => url.startsWith('mpv-sid:') || url.startsWith('exo-sid:') || url.startsWith('lgs-sid:');

  static bool _cameWithVideo(sub.SubtitleTrack? t) => t != null && (t.provider == 'Built in' || _isBuiltIn(t.url));
  String get _sidPrefix => _tvPlayer ? 'lgs-sid:' : (_media3 ? 'exo-sid:' : 'mpv-sid:');

  Future<String> _writeSub(sub.SubtitleTrack track, String content, {bool opening = true}) async {
    final dir = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}vyse_subs');
    await dir.create(recursive: true);
    final ext = content.trimLeft().startsWith('WEBVTT') ? 'vtt' : (content.contains('[Script Info]') ? 'ass' : 'srt');
    final lang = track.lang.split('-').first.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    final file = File('${dir.path}${Platform.pathSeparator}${track.url.hashCode.toUnsigned(32)}${lang.length >= 2 && lang.length <= 3 ? '.$lang' : ''}${opening ? '' : '.2'}.$ext');
    await file.writeAsString(opening ? OpeningLine.into(content) : content);
    return file.path;
  }

  Future<void> _pickQuality(int? i, {String? note}) async {
    if (i == _variant || _sources.isEmpty) return;
    final src = _sources[_source];
    final at = _position.value;
    _switch(note ?? (i == null ? 'Picking quality' : 'Switching to ${_variants[i].label}'), () => _variant = i,
        hold: note == null ? const Duration(milliseconds: 2400) : const Duration(seconds: 5));
    _playUrl = i != null
        ? _variants[i].url
        : (src.hls && !_nativeHlsSeek && _variants.isNotEmpty ? StreamProxy.narrow(src.url, _highest.url) : src.url);
    if (!src.hls && !(!_notMpv && _isDashUrl(_playUrl))) {
      _playUrl = i != null ? _variants[i].url : src.url;
      _holdAt(at);
      await _prepOpen();
      await _open(pz.Media(_playUrl, headers: src.headers, start: at), play: _playing);
      return;
    }
    final url = _playUrl;
    final frag = !_nativeHlsSeek && await StreamProxy.instance.fragmentedStart(url, 0).then((s) => s != null, onError: (Object _) => false);
    final tl = frag ? await StreamProxy.instance.timeline(url).catchError((Object _) => null) : null;
    if (!mounted || url != _playUrl) return;
    _timeline = tl;
    _fragmented = frag && tl == null;
    _holdAt(at);
    await _reopenAt(at);
  }

  void _pickSource(int i) {
    if (i == _source) return;
    final at = _position.value;
    _switch('Switching to ${_sources[i].server}', () => _source = i);
    _playSource(_sources[i], at: at);
    if (widget.anime != null) _useAnimeExtras(_sources[i], _loadId);
  }

  String? _audioWanted;
  int _audioSetFor = -1;

  void _audioByLanguage(List<pz.AudioTrack> audio) {
    final want = _audioWanted ?? AppSettings.audioLanguage.value;
    if (want.isEmpty || audio.length < 2 || _audioSetFor == _openSeq) return;
    final seq = _openSeq;
    final match = audio.where((t) => _audioName(t) == want).firstOrNull ??
        audio.where((t) => (t.title ?? '').toLowerCase().contains(want.toLowerCase())).firstOrNull;
    if (match == null) return;
    _audioSetFor = seq;
    Timer(const Duration(milliseconds: 250), () {
      if (!mounted || seq != _openSeq || _audioNow?.id == match.id) return;
      unawaited(_player.selectAudioTrack(match).catchError((Object _) {}));
    });
  }

  String _audioName(pz.AudioTrack t) {
    final lang = t.language;
    if (lang != null && lang.isNotEmpty && lang != 'und') return sub.languageName(lang);
    final title = t.title;
    if (title != null && title.isNotEmpty) return title;
    final said = _films ? _playingLink?.audio : null;
    if (said != null && _audioTracks.length == 1 && audioLabel(said) == said) return said;
    return 'Track ${t.id}';
  }

  String _audioInfo(pz.AudioTrack t, {required bool single}) {
    final ch = t.channels;
    return [
      if (t.title != null && t.title!.isNotEmpty && t.title != _audioName(t)) t.title!,
      switch (ch) { 1 => 'Mono', 2 => 'Stereo', 6 => '5.1', 8 => '7.1', null => null, _ => '$ch channels' },
      if (t.codec != null && t.codec!.isNotEmpty) t.codec!.toUpperCase(),
      if (single) 'the only audio on this server',
    ].whereType<String>().join(' · ');
  }

  String get _nowQuality {
    if (_videoW > 0) return qualityLabel(_videoW, _videoH);
    final v = _variant;
    if (v != null && v < _variants.length) return _variants[v].label;
    if (_variants.isNotEmpty) return _variants.first.label;
    return _sources.isEmpty ? '' : _sources[_source].quality;
  }

  bool get _hasAuto => _sources.isNotEmpty && _sources[_source].qualities.isEmpty && _variants.length > 1;

  StreamVariant get _highest => _variants.firstWhere((v) => !v.decoderDoubt, orElse: () => _variants.first);

  static int? _preferredPick(List<StreamVariant> variants) {
    final want = AppSettings.preferredQuality.value;
    if (want == 'auto' || variants.length < 2) return null;
    final sized = [for (var i = 0; i < variants.length; i++) if (variants[i].lines > 0) i];
    if (want == 'best') {
      if (sized.isEmpty) {
        var top = 0;
        for (var i = 1; i < variants.length; i++) {
          if (variants[i].bandwidth > variants[top].bandwidth) top = i;
        }
        return top;
      }
      return sized.reduce((a, b) => variants[b].lines > variants[a].lines || (variants[b].lines == variants[a].lines && variants[b].bandwidth > variants[a].bandwidth) ? b : a);
    }
    final h = int.tryParse(want);
    if (h == null || sized.isEmpty) return null;
    int? best, smallest;
    for (final i in sized) {
      final l = variants[i].lines;
      if (l <= h && (best == null || l > variants[best].lines)) best = i;
      if (smallest == null || l < variants[smallest].lines) smallest = i;
    }
    return best ?? smallest;
  }

  static int _mpvStart(List<StreamVariant> variants) {
    int? best, smallest;
    for (var i = 0; i < variants.length; i++) {
      final l = variants[i].lines;
      if (l <= 0) continue;
      if (l <= 1080 && (best == null || l > variants[best].lines)) best = i;
      if (smallest == null || l < variants[smallest].lines) smallest = i;
    }
    if (best != null) return best;
    if (smallest != null) return smallest;
    var top = 0;
    for (var i = 1; i < variants.length; i++) {
      if (variants[i].bandwidth > variants[top].bandwidth) top = i;
    }
    return top;
  }

  int? _stepDownTarget({int? failedLines}) {
    if (_variants.length < 2) return null;
    final v = _variant;
    final now = failedLines != null && failedLines > 0 ? failedLines : (v != null && v < _variants.length ? _variants[v].lines : 0);
    final top = now > 0 ? now : 100000;
    if (top <= 1080) return null;
    int? best, next;
    for (var i = 0; i < _variants.length; i++) {
      final l = _variants[i].lines;
      if (l <= 0 || l >= top || i == v) continue;
      if (l <= 1080 && (best == null || l > _variants[best].lines)) best = i;
      if (next == null || l > _variants[next].lines) next = i;
    }
    return best ?? next;
  }

  bool _stepDown(pz.PlayerError e) {
    if (_sources.isEmpty || _source >= _sources.length) return false;
    final m = RegExp(r'(\d+)×(\d+)').firstMatch(e.message);
    final failed = m == null ? null : StreamVariant.linesOf(qualityLabel(int.parse(m[1]!), int.parse(m[2]!)));
    final to = _stepDownTarget(failedLines: failed);
    if (to == null) return false;
    final v = _variant;
    final from = v != null && v < _variants.length ? _variants[v].label : (m == null ? 'this quality' : qualityLabel(int.parse(m[1]!), int.parse(m[2]!)));
    final label = _variants[to].label;
    final src = _sources[_source];
    _gaveUp = false;
    SubLog.line('Media3: $from is too big for this device\'s decoder, stepping down to $label (${PlaybackReport.scrub(e.message)})');
    unawaited(() async {
      Map<String, dynamic> stats = const {};
      try {
        stats = await _player.getStats();
      } catch (_) {}
      if (!mounted || _sources.isEmpty || _sources[_source] != src) return;
      final said = [
        PlaybackReport.scrub(e.message),
        if (stats['videoTrackSupport'] is String) stats['videoTrackSupport'] as String,
        if (stats['videoDecoderLimit'] is String) stats['videoDecoderLimit'] as String,
      ].join('\n');
      _editReport((r) => r.withStepDown(from: from, to: label, why: said));
      await _pickQuality(to, note: "This TV can't decode $from here · playing $label");
      if (mounted && !_started && _sources.isNotEmpty && _sources[_source] == src) _watchStart(src, _openSeq);
    }());
    return true;
  }

  late final bool _mpvSubtitles = !_tvPlayer;

  static List<Listenable> get _subtitleSettings => SubtitleStyle.settings;

  void _subtitleStyleChanged() => unawaited(_applySubtitleStyle());

  Future<void> _applySubtitleStyle() async {
    if (!_mpvSubtitles) return;
    await SubtitleStyle.apply(_player);
    _subPos = -1;
    if (mounted) setState(() {});
  }

  double _subPos = 100;

  void _syncSubPos(double pos) {
    final p = pos.clamp(40.0, 100.0).roundToDouble();
    if (p == _subPos) return;
    _subPos = p;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _subPos != p) return;
      _player.setProperty('sub-pos', p.toStringAsFixed(0)).catchError((Object _) {});
    });
  }


  static final List<Listenable> _soundSettings = [
    AppSettings.audioDelayMs,
    AppSettings.audioPassthrough,
    AppSettings.audioChannels,
    AppSettings.volumeLevelling,
    AppSettings.hdrOutput,
  ];

  void _soundChanged() {
    unawaited(_applySound());
    if (mounted) setState(() {});
  }

  pz.AudioChannelLimit get _channelLimit => switch (AppSettings.audioChannels.value) {
    'surround51' => pz.AudioChannelLimit.surround51,
    'stereo' => pz.AudioChannelLimit.stereo,
    _ => pz.AudioChannelLimit.original,
  };

  Future<void> _applySound() async {
    if (_tvPlayer) return;
    Future<void> safe(Future<void> Function() f) async {
      try {
        await f();
      } catch (_) {}
    }

    await safe(() => _player.setProperty('audio-delay', (AppSettings.audioDelayMs.value / 1000).toStringAsFixed(3)));
    await safe(() => _player.setAudioChannelLimit(_channelLimit, centerBoostDb: 0, normalize: true));
    await safe(() => _player.setAudioNormalization(AppSettings.volumeLevelling.value));
    await safe(() => _player.setAudioPassthrough(AppSettings.audioPassthrough.value && !_passthroughGivenUp));
    if (Platform.isWindows || Platform.isLinux) await safe(() => _player.setProperty('hdr-enabled', AppSettings.hdrOutput.value ? 'yes' : 'no'));
  }

  void _nudgeDelay(int ms) => AppSettings.audioDelayMs.set((AppSettings.audioDelayMs.value + ms).clamp(-5000, 5000));

  String get _delayLabel {
    final ms = AppSettings.audioDelayMs.value;
    if (ms == 0) return 'In sync';
    return '${ms > 0 ? '+' : '−'}${(ms.abs() / 1000).toStringAsFixed(2)} s';
  }


  static final List<Listenable> _pictureSettings = [AppSettings.upscaler, AppSettings.ambientLight];

  void _pictureChanged() {
    unawaited(_applyPicture());
    if (mounted) setState(() {});
  }

  Future<void> _applyPicture() async {
    if (_notMpv) return;
    await _effects.apply(
      upscaler: pz.Upscaler.chosen(AppSettings.upscaler.value),
      ambient: AppSettings.ambientLight.value && _shapeNow == PictureShape.fit,
      videoAspect: _videoW > 0 && _videoH > 0 ? _videoW / _videoH : null,
    );
  }

  void _setZoom(int percent) {
    final z = percent.clamp(50, 200);
    setState(() => _zoom = z);
    _player.setVideoZoom(z / 100).catchError((Object _) {});
    if (!Platform.isIOS && !Platform.isMacOS) {
      _player.setProperty('video-zoom', (math.log(z / 100) / math.ln2).toStringAsFixed(4)).catchError((Object _) {});
    }
    unawaited(_applyShape());
  }

  PictureShape get _shapeNow => widget.mini || pz.Pip.active.value ? PictureShape.fit : _shape;

  void _setShape(PictureShape s, {bool note = false}) {
    if (s.kept) AppSettings.pictureShape.set(s.id);
    if (note) {
      _switch('Aspect ratio: ${s.label}', () => _shape = s);
    } else {
      setState(() => _shape = s);
    }
    unawaited(_applyShape());
    unawaited(_applyPicture());
  }

  Future<void> _applyShape({bool fresh = false}) async {
    if (fresh) _shapeSent.clear();
    final s = _shapeNow;
    final box = (_videoKey.currentContext?.findRenderObject() as RenderBox?)?.size;
    _shapeBox = box;
    final want = {
      'fit': '${s.boxFit}',
      'video-aspect-override': s.aspectOverride(box),
      'panscan': s.panscan,
      'sub-ass-force-margins': s.forceMargins(zoomPercent: _zoom) ? 'yes' : 'no',
    };
    for (final MapEntry(:key, :value) in want.entries) {
      if (_shapeSent[key] == value) continue;
      _shapeSent.remove(key);
      try {
        if (key == 'fit') {
          await _player.setBoxFitMode(s.boxFit);
        } else {
          await _player.setProperty(key, value);
        }
        _shapeSent[key] = value;
      } catch (_) {}
    }
  }

  void _turn() {
    final size = MediaQuery.sizeOf(context);
    _turned = true;
    unawaited(SystemChrome.setPreferredOrientations(
      size.width > size.height ? const [DeviceOrientation.portraitUp] : const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    ));
    _poke();
  }

  void _openSideways() {
    if (!_turnable || widget.mini || (widget.embedded && !widget.expanded) || !AppSettings.playSideways.value) return;
    _turned = true;
    unawaited(SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]));
  }

  void _letGoOfTurn() {
    if (!_turned) return;
    _turned = false;
    unawaited(SystemChrome.setPreferredOrientations(const []));
  }

  bool get _turnable => (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) && !tvMenus;


  void _setSleep(int minutes) {
    _sleepTimer?.cancel();
    setState(() {
      _sleepMinutes = minutes == 0 ? null : minutes;
      _sleepAt = minutes > 0 ? DateTime.now().add(Duration(minutes: minutes)) : null;
    });
    if (minutes > 0) _sleepTimer = Timer(Duration(minutes: minutes), _sleepNow);
  }

  void _sleepNow() {
    _sleepTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _sleepMinutes = null;
      _sleepAt = null;
      _upNext = null;
    });
    _player.pause();
    showToast(context, const Text('Sleep timer: paused', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.bedtime_rounded);
  }

  String get _sleepTitle {
    final at = _sleepAt;
    if (_sleepMinutes == -1) return 'Pauses when this episode ends';
    if (at != null) return 'Pauses at ${TimeOfDay.fromDateTime(at).format(context)}';
    return 'Pause playback after';
  }


  Future<void> _maybeMatchDisplay() async {
    if (!AppSettings.matchRefreshRate.value || widget.embedded || _displayTried) return;
    if (Platform.isWindows && !_fullscreen) return;
    _displayTried = true;
    final id = _loadId;
    var fps = 0.0;
    for (var tries = 0; tries < (_notMpv ? 6 : 1) && fps <= 0; tries++) {
      if (tries > 0) await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted || id != _loadId) return;
      String? raw;
      try {
        raw = await _player.getProperty('container-fps');
      } catch (_) {}
      fps = double.tryParse(raw ?? '') ?? 0;
    }
    if (!mounted || id != _loadId || fps <= 0) return;
    await _display.match(fps: fps, duration: _duration.value, width: _videoW, height: _videoH);
  }

  void _pipChanged() {
    if (mounted) setState(() {});
    unawaited(_applyShape());
  }

  Widget _pipView() {
    final video = pz.VesperVideo(key: _videoKey, player: _player);
    if (kIsWeb || !(Platform.isWindows || Platform.isLinux)) return Material(color: Colors.transparent, child: video);
    return Material(
      color: Colors.transparent,
      child: CallbackShortcuts(
        bindings: {
          ...backBindings(pz.Pip.exit),
          const SingleActivator(LogicalKeyboardKey.space): _togglePause,
        },
        child: Focus(
          autofocus: true,
          child: _MiniPlayer(video: video, playing: _playing, onTogglePause: _togglePause, onExpand: pz.Pip.exit),
        ),
      ),
    );
  }

  Future<void> _enterPip() async {
    setState(() {
      _panel = false;
      _chrome = false;
    });
    final err = await pz.Pip.enter(width: _videoW > 0 ? _videoW : 16, height: _videoH > 0 ? _videoH : 9);
    if (err != null && mounted) {
      showToast(context, Text(err, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.picture_in_picture_alt_rounded);
    }
  }

  bool get _canCopyLink => _playUrl.isNotEmpty && !AppSettings.hideCopyAndDownload.value;

  bool get _linkIsLocal {
    final host = Uri.tryParse(_playUrl)?.host ?? '';
    return host == '127.0.0.1' || host == 'localhost' || host == '::1';
  }

  bool get _canDownload {
    if (!NavLayout.downloadsHere || AppSettings.hideCopyAndDownload.value || _sources.isEmpty || _playUrl.isEmpty || _loadingSources) return false;
    final s = widget.server;
    return s == null || (s is DirectPlayback && s.downloadable && !s.isLocal);
  }

  Future<void> _download() async {
    if (!_canDownload) return;
    final src = _sources[_source];
    final ep = _ep;
    final url = _playUrl;
    final u = Uri.tryParse(url.split('#').first);
    final detail = ep != null ? [ep.code, ?ep.name].join(' · ') : (widget.media.year ?? '');
    void say(String text, {IconData icon = Icons.download_rounded}) {
      if (mounted) showToast(context, Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: icon);
    }

    try {
      final lookup = await _downloadLookup();
      final meta = <String, Object?>{'lookup': ?lookup};
      final DownloadRequest r;
      final hash = _torrent ?? (_linkIsLocal ? u?.queryParameters['link'] : null);
      final index = int.tryParse(u?.queryParameters['index'] ?? '');
      if (hash != null && hash.isNotEmpty && index != null && _linkIsLocal) {
        final file = await Torrents.fileOf(hash, index);
        r = DownloadRequest(
          title: widget.media.title,
          detail: detail,
          poster: widget.media.poster(),
          kind: DownloadKind.torrent,
          url: url,
          torrentHash: hash,
          torrentFile: index,
          trackers: _pick?.stream.trackers ?? const [],
          torrentTitle: _pick?.stream.release,
          extension: RegExp(r'\.([A-Za-z0-9]{2,4})$').firstMatch(file?.path ?? '')?[1],
          meta: meta,
        );
      } else if (_linkIsLocal || u == null || !u.scheme.startsWith('http')) {
        throw const DownloadRefused("This source can't be downloaded. Pick another one from Sources and try again.");
      } else {
        r = DownloadRequest(
          title: widget.media.title,
          detail: detail,
          poster: widget.media.poster(),
          kind: src.hls ? DownloadKind.hls : DownloadKind.file,
          url: url,
          headers: src.headers,
          exactHeaders: widget.server is DirectPlayback,
          audioLanguage: _audioNow?.language,
          subtitleLanguage: AppSettings.subtitleLanguage.value,
          meta: meta,
        );
      }
      final item = await Downloads.instance.add(r);
      say('Added to Downloads: ${[widget.media.title, ?ep?.code].join(' · ')}');
      unawaited(_saveSubtitleWith(item));
      if (mounted) setState(() => _panel = false);
    } on DownloadRefused catch (e) {
      say(e.message, icon: Icons.error_outline_rounded);
    } catch (_) {
      say("Couldn't start the download.", icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _saveSubtitleWith(DownloadItem d) async {
    try {
      final on = _activeSubTrack;
      sub.SubtitleTrack? track = on != null && !_cameWithVideo(on) ? on : null;
      if (track == null && on == null) {
        final mine = sub.inLanguage(_subtitleTracks, sub.preferredLang()).where((t) => !_isBuiltIn(t.url) && t.provider != 'Built in').toList();
        track = mine.where((t) => !t.translated).firstOrNull ?? mine.firstOrNull;
      }
      if (track != null) {
        final content = _subCache[track.url] ?? await sub.fetchSubtitleContent(track);
        await Downloads.instance.saveSubtitle(d, content, lang: track.lang, language: track.language);
      }
    } catch (_) {}
  }

  Future<Map<String, Object?>?> _downloadLookup() async {
    final ep = _ep;
    try {
      final a = widget.anime;
      if (a != null) {
        final spot = await AnimeTmdb.find(a.anime, ep?.number ?? 1).timeout(const Duration(seconds: 6));
        if (spot == null) return null;
        return {'tmdb': spot.tmdbId, 'tv': !spot.movie, 'season': ?spot.season, 'episode': ?spot.episode};
      }
      if (!widget.media.tmdbKnown || widget.server != null) return null;
      final (s, e) = await MetaAddons.tmdbEpisode(widget.media, ep?.season, ep?.number);
      return {'tmdb': widget.media.id, 'tv': widget.media.isTv, 'season': ?s, 'episode': ?e};
    } catch (_) {
      return null;
    }
  }

  Future<void> _copyLink() async {
    if (!_canCopyLink) return;
    await Clipboard.setData(ClipboardData(text: _playUrl));
    if (!mounted) return;
    showToast(context, const Text('Link copied', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.link_rounded);
  }

  Future<void> _openExternal(pz.ExternalPlayer p) async {
    if (_playUrl.isEmpty) return;
    final ep = _ep;
    final title = ep == null ? widget.media.title : '${widget.media.title} · ${ep.code}';
    final headers = _sources.isEmpty ? const <String, String>{} : _sources[_source].headers;
    final err = await p.open(_playUrl, start: _position.value, title: title, headers: headers);
    if (!mounted) return;
    if (err == null) {
      unawaited(_player.pause());
      setState(() => _panel = false);
    }
    showToast(
      context,
      Text(err ?? 'Playing in ${p.name} · Vesper Movies is paused', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      icon: err == null ? Icons.open_in_new_rounded : Icons.error_outline_rounded,
    );
  }

  void _applySubDelay() {
    _player.setProperty('sub-delay', (_subOffset - _offset).toStringAsFixed(3));
  }

  Future<void> _loadAndPlay() async {
    final id = ++_loadId;
    _externalLaunched = false;
    final ep = _ep;
    final viaNext = _nextPressed;
    _nextPressed = false;
    final saved = widget.server != null ? null : WatchProgress.find(widget.media);
    _resumeAt = _resumeOverride ??
        (saved != null && saved.season == ep?.season && saved.episode == ep?.number && saved.fraction < WatchProgress.finishedAt ? saved.position : null);
    _resumeOverride = null;
    final sameEp = saved != null && saved.season == ep?.season && saved.episode == ep?.number;
    _restoreSub = sameEp ? saved.subtitle : null;
    _autoOffset = null;
    if (_restoreSub != null && _restoreSub!['off'] != true) {
      _subOffset = saved!.subDelay;
      if (_restoreSub!['autoSync'] == true) {
        _autoOffset = _subOffset;
        _autoOffsetFor = _restoreSub!['url'] as String?;
      }
    }
    _player.stop();
    _subPath = null;
    _autoSyncStop();
    setState(() {
      _loadingSources = true;
      _started = false;
      _error = null;
      _failure = null;
      _loadNote = null;
      _sources = [];
      _source = 0;
      _segments = const [];
      _segNow = null;
      _segDismissed.clear();
      _serverState.clear();
      _userPicked = false;
      _chapters = const [];
      _buffered.value = Duration.zero;
      _subtitleTracks = [];
      _builtIn = const [];
      _embeddedSid = null;
      _subsChosen = false;
      _activeSubTrack = null;
      _secondarySubTrack = null;
      _secondarySubPath = null;
      _cues = const [];
      _subsLoading = true;
    });
    _animeStreams.clear();
    _addonSubs = const [];
    _siteSubs = const [];
    _subFailed.clear();
    if (widget.server != null) return _loadServer(id);
    if (_pick != null) return _loadPicked(id, viaNext: viaNext);
    if (widget.anime != null) return _loadAnime(id);
    if (!widget.media.tmdbKnown) {
      setState(() {
        _loadingSources = false;
        _error = "${widget.media.title} isn't on TMDB, so Vesper Movies's sources can't find it. Turn off Streaming mode to play it from your addons.";
      });
      return;
    }
    final (fs, fe) = await MetaAddons.tmdbEpisode(widget.media, ep?.season, ep?.number);
    if (!mounted || id != _loadId) return;
    final subs = _filmSubtitles(ep);
    if (!widget.media.isTv || ep != null) {
      fetchSegments(tmdbId: widget.media.id, season: fs, episode: fe).then((s) {
        if (mounted && id == _loadId) setState(() => _segments = s);
      });
    }
    final session = _session = FilmSession(
      tmdbId: widget.media.id,
      isTv: widget.media.isTv,
      season: fs,
      episode: fe,
      order: activeFilmSources(),
      dash: _notMpv || !Platform.isLinux,
      onChange: () {
        if (mounted && id == _loadId) setState(() {});
      },
    )..warmUp();
    _playingLink = null;
    _wanted = null;
    _allAtOnce = askAllSourcesAtOnce;
    final first = saved?.server;
    bool stop() => !mounted || id != _loadId || _userPicked;
    final want = AppSettings.audioLanguage.value;
    FilmLink? inLanguage;
    if (first == null && want.isNotEmpty && AppSettings.audioServers.value) {
      final own = _ownLanguage ?? await TitleFacts.language(widget.media);
      if (!mounted || id != _loadId) return;
      if (!sameLanguage(own, want)) {
        setState(() => _loadNote = 'Looking for a server in $want…');
        inLanguage = await session.firstHitIn(want, stop: stop);
        if (!mounted || id != _loadId) return;
        setState(() => _loadNote = null);
      }
    }
    final gathering = inLanguage == null && _allAtOnce && AppSettings.preferredQuality.value != 'auto';
    if (gathering) setState(() => _loadNote = 'Finding the best quality…');
    final hit = inLanguage ?? await (_allAtOnce ? _hitAll(session, stop) : session.firstHit(first: first, stop: stop));
    if (!mounted || id != _loadId) return;
    if (gathering && _loadNote == 'Finding the best quality…') setState(() => _loadNote = null);
    if (!_userPicked) {
      if (hit == null) {
        setState(() {
          _loadingSources = false;
          _error = 'No sources found';
        });
      } else {
        await _playLink(hit);
        if (_allAtOnce) {
          _audiosTimer?.cancel();
          _audiosTimer = Timer(const Duration(seconds: 20), () {
            if (mounted && id == _loadId) unawaited(session.readAudios(skip: (l) => l == _playingLink));
          });
        }
      }
    }
    _loadSubtitles(id, await subs);
  }


  Future<void> _loadServer(int id) async {
    final ServerStream stream;
    try {
      stream = await widget.server!.open(_ep);
    } catch (e) {
      if (!mounted || id != _loadId) return;
      setState(() {
        _loadingSources = false;
        _subsLoading = false;
        _error = serverError(e);
      });
      return;
    }
    if (!mounted || id != _loadId) return;
    final src = stream.source;
    stream.segments?.then((s) {
      if (mounted && id == _loadId) setState(() => _segments = s);
    });
    setState(() {
      _sources = [src];
      _source = 0;
      _loadingSources = false;
      _serverState[src.server] = _Srv.ready;
    });
    _resumeAt ??= stream.resumeAt;
    await _playSource(src, at: _resumeAt);
    if (!mounted || id != _loadId) return;
    _loadSubtitles(id, stream.subtitles);
    stream.moreSubtitles?.then((more) {
      if (mounted && id == _loadId && more.isNotEmpty) _loadSubtitles(id, [...stream.subtitles, ...more]);
    });
  }


  Future<List<sub.SubtitleTrack>> _addonSubtitles(PlayerEpisode? ep) async {
    final picked = _pick?.stream;
    final own = picked?.subtitles ?? const <sub.SubtitleTrack>[];
    if (Addons.subtitleAddons.isEmpty) return own;
    try {
      final t = await Addons.target(widget.media, season: ep?.season, episode: ep?.number, anime: widget.anime?.anime);
      return [...own, ...await Addons.subtitles(t, filename: picked?.filename, size: picked?.sizeBytes)];
    } catch (_) {
      return own;
    }
  }

  Future<List<sub.SubtitleTrack>> _filmSubtitles(PlayerEpisode? ep) async {
    Future<List<sub.SubtitleTrack>> sites() async {
      if (!widget.media.tmdbKnown) return const [];
      final (s, e) = await MetaAddons.tmdbEpisode(widget.media, ep?.season, ep?.number);
      return sub.fetchSubtitles(widget.media, season: s, episode: e);
    }

    final l = await Future.wait([
      sites().catchError((Object _) => <sub.SubtitleTrack>[]),
      _addonSubtitles(ep),
    ]);
    return [...l[0], ...l[1]];
  }

  void _fetchAddonSubs(int id) {
    _addonSubtitles(_ep).then((l) {
      if (!mounted || id != _loadId || l.isEmpty) return;
      _addonSubs = l;
      if (_sources.isNotEmpty && _source < _sources.length) _useAnimeExtras(_sources[_source], id);
    });
    _fetchSiteSubs(id);
  }

  void _fetchSiteSubs(int id) {
    final a = widget.anime?.anime;
    if (a == null || _siteSubsFor == id) return;
    _siteSubsFor = id;
    final n = _ep?.number ?? 1;
    unawaited(() async {
      try {
        final spot = await AnimeTmdb.find(a, n);
        SubLog.line(spot == null ? 'ANIME on TMDB: episode $n not found' : 'ANIME on TMDB: episode $n is $spot');
        if (spot == null || !mounted || id != _loadId) return;
        final l = await sub.fetchSubtitlesFor(spot.tmdbId, tv: !spot.movie, season: spot.season, episode: spot.episode);
        if (!mounted || id != _loadId || l.isEmpty) return;
        _siteSubs = l;
        if (_sources.isNotEmpty && _source < _sources.length) _useAnimeExtras(_sources[_source], id);
      } catch (e) {
        SubLog.line('ANIME on TMDB: $e');
      }
    }());
  }

  void _watchTorrent(String hash) {
    _torrent = hash;
    _torrentTimer?.cancel();
    _torrentTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!mounted || _torrent != hash || !(_buffering || _loadingSources)) return;
      final t = await Torrents.stats(hash);
      if (t == null || !mounted || _torrent != hash) return;
      final speed = t.downloadSpeed >= 1e6 ? '${(t.downloadSpeed / 1e6).toStringAsFixed(1)} MB/s' : '${(t.downloadSpeed / 1e3).round()} KB/s';
      final note = t.fileStats.isEmpty
          ? (t.activePeers > 0 ? 'Getting the file list from ${t.activePeers} peers…' : 'Finding peers…')
          : '${t.activePeers} peers · $speed';
      if (note != _torrentNote) setState(() => _torrentNote = note);
    });
  }


  Future<void> _scanEmbedded() async {
    if (!mounted) return;
    final mpv = _player;
    final id = _loadId;
    Future<String> get(String p) async {
      try {
        return await mpv.getProperty(p) ?? '';
      } catch (_) {
        return '';
      }
    }

    final found = <sub.SubtitleTrack>[];
    if (_notMpv) {
      for (final t in _player.state.tracks.subtitle) {
        if (t.isExternal || t.id == 'no' || t.id == 'auto') continue;
        final codec = (t.codec ?? '').toLowerCase();
        final lang = t.language ?? '';
        found.add(sub.subtitleTrack(
          'builtin-${t.id}',
          'Built in',
          lang.isEmpty ? 'und' : lang,
          '$_sidPrefix${t.id}',
          release: [if ((t.title ?? '').isNotEmpty) t.title!, if (t.isForced) 'Forced'].join(' · '),
          format: codec.contains('ass') || codec.contains('ssa') ? 'ass' : 'srt',
        ));
      }
    }
    final n = _notMpv ? 0 : int.tryParse(await get('track-list/count')) ?? 0;
    for (var i = 0; i < n; i++) {
      if (await get('track-list/$i/type') != 'sub' || await get('track-list/$i/external') == 'yes') continue;
      final codec = (await get('track-list/$i/codec')).toLowerCase();
      if (!const {'subrip', 'srt', 'ass', 'ssa', 'webvtt', 'mov_text', 'text'}.contains(codec)) continue;
      final sid = await get('track-list/$i/id');
      final lang = await get('track-list/$i/lang');
      final title = await get('track-list/$i/title');
      final forced = await get('track-list/$i/forced') == 'yes';
      found.add(sub.subtitleTrack(
        'builtin-$sid',
        'Built in',
        lang.isEmpty ? 'und' : lang,
        'mpv-sid:$sid',
        release: [if (title.isNotEmpty) title, if (forced) 'Forced'].join(' · '),
        format: codec == 'ass' || codec == 'ssa' ? 'ass' : 'srt',
      ));
    }
    if (!mounted || id != _loadId) return;
    final chapters = <PlayerChapter>[];
    final count = int.tryParse(await get('chapter-list/count')) ?? 0;
    for (var i = 0; i < count; i++) {
      final at = double.tryParse(await get('chapter-list/$i/time'));
      if (at == null) continue;
      final title = (await get('chapter-list/$i/title')).trim();
      chapters.add(PlayerChapter(Duration(milliseconds: ((at + _offset) * 1000).round()), title.isEmpty ? 'Chapter ${i + 1}' : title));
    }
    if (!mounted || id != _loadId) return;
    final files = _builtIn.where((t) => !_isBuiltIn(t.url));
    setState(() {
      _builtIn = [...found, ...files];
      _chapters = chapters;
    });
    final again = _rePick;
    if (again != null && found.isNotEmpty) {
      _rePick = null;
      final t = found.where((b) => b.lang == again.$1 && b.release == again.$2).firstOrNull ?? found.where((b) => b.lang == again.$1).firstOrNull;
      if (t != null) {
        unawaited(_setSubtitleTrack(t));
        return;
      }
    }
    _pickBuiltIn(id);
    unawaited(_autoSyncArm());
  }

  List<SourceBadge> get _nowBadges {
    final p = _pick?.stream;
    if (p != null) return p.badges;
    final w = _videoW;
    if (w <= 0) return const [];
    return Badges.of(w >= 3000 ? '2160p' : (w >= 1800 ? '1080p' : (w >= 1200 ? '720p' : '480p')));
  }

  Future<void> _torrentSubtitles(String hash, int id) async {
    final files = await Torrents.subtitleFiles(hash);
    if (files.isEmpty || !mounted || id != _loadId) return;
    final tracks = <sub.SubtitleTrack>[];
    for (final (i, f) in files.indexed) {
      final name = f.path.split(RegExp(r'[/\\]')).last;
      final words = name.replaceFirst(RegExp(r'\.[^.]+$'), '').split(RegExp(r'[\s._\-\[\]()]+')).where((w) => w.isNotEmpty).toList();
      String? lang;
      for (final w in words.reversed.take(3)) {
        lang = sub.exactLanguage(w);
        if (lang != null) break;
      }
      final ext = name.split('.').last.toLowerCase();
      tracks.add(sub.subtitleTrack('torrent-$i', 'Built in', lang ?? 'und', f.url, release: name, format: ext == 'ssa' ? 'ass' : ext));
    }
    if (!mounted || id != _loadId) return;
    setState(() => _builtIn = [..._builtIn.where((t) => _isBuiltIn(t.url)), ...tracks]);
    _pickBuiltIn(id);
  }

  void _pickBuiltIn(int id) {
    final r = _restoreSub;
    if (r != null && !_subsChosen && id == _loadId) {
      final url = r['url'];
      if (url is String && _isBuiltIn(url) && !url.startsWith(_sidPrefix)) {
        _restoreSub = null;
      } else {
        if (url is String && _isBuiltIn(url)) {
          final t = _builtIn.where((b) => b.url == url).firstOrNull;
          if (t != null) {
            _restoreSub = null;
            _subsChosen = true;
            _setSubtitleTrack(t);
          }
        }
        return;
      }
    }
    if (!AppSettings.subtitlesEnabled || _subsChosen || id != _loadId) return;
    if (_activeSubTrack?.provider == 'Built in') return;
    final mine = sub.inLanguage(_builtIn, sub.preferredLang());
    final pick = mine.where((t) => !t.release.contains('Forced')).firstOrNull ?? mine.firstOrNull;
    if (pick != null) _setSubtitleTrack(pick);
  }

  void _usePick(AddonPick p) {
    setState(() => _sourcesOverlay = false);
    final now = _pick?.stream;
    if (now != null && p.stream.sameAs(now)) return;
    _resumeOverride = _position.value > const Duration(seconds: 5) ? _position.value : null;
    _pick = p;
    _bestPicked = false;
    _bestRest = const [];
    _switch('Switching to ${p.stream.addon.name}', () {});
    _loadAndPlay();
  }


  bool _bestPicked = false;
  List<AddonPick> _bestRest = const [];
  int _bestTries = 0;
  List<AddonPick> _againRest = const [];
  int _againTries = 0;

  bool _nextPressed = false;

  bool get _autoBest => _bestPicked && AppSettings.autoplayBest.value;

  Future<List<AddonPick>> _findBest(PlayerEpisode? ep, {AddonPick? like}) async {
    try {
      final t = like?.target.withEpisode(ep?.season, ep?.number) ??
          await Addons.target(widget.media, season: ep?.season, episode: ep?.number, anime: widget.anime?.anime);
      final p2p = !AppSettings.disableTorrentDebrid.value && AppSettings.p2pStreaming.value;
      final list = await Addons.best(t, where: (s) => !s.torrent || (!AppSettings.disableTorrentDebrid.value && (Debrid.active || p2p)));
      final group = like?.stream.bingeGroup;
      if (group != null && list.isNotEmpty) {
        final same = list.takeWhile((s) => s.rank == list.first.rank).where((s) => s.bingeGroup == group).firstOrNull;
        if (same != null) {
          list
            ..remove(same)
            ..insert(0, same);
        }
      }
      final want = AppSettings.audioLanguage.value;
      if (want.isNotEmpty && AppSettings.audioServers.value && !sameLanguage(_ownLanguage, want)) {
        final inIt = [for (final s in list) if (s.languages.any((l) => sameLanguage(l, want))) s];
        if (inIt.isNotEmpty && inIt.length < list.length) {
          list
            ..removeWhere(inIt.contains)
            ..insertAll(0, inIt);
        }
      }
      return [for (final s in list) AddonPick(s, t)];
    } catch (_) {
      return const [];
    }
  }

  void _useBest(List<AddonPick> found) {
    _pick = found.first;
    _bestRest = found.sublist(1);
    _bestPicked = true;
    _bestTries = 0;
    final s = found.first.stream;
    showToast(
      context,
      Text(
        'Best source: ${[if (s.quality != 'SD') s.quality, ?s.audio, ?s.channels, s.addon.name].join(' · ')}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: Icons.auto_awesome_rounded,
    );
  }

  bool _nextBest(int id, {String? like}) {
    if (!mounted || id != _loadId) return false;
    if (_againRest.isNotEmpty && _againTries < 3 && _pick?.stream.plugin != null) {
      _againTries++;
      _pick = _againRest.first;
      _againRest = _againRest.sublist(1);
      setState(() {
        _error = null;
        _loadingSources = true;
        _loadNote = "That one didn't play. Trying the next closest…";
      });
      unawaited(_loadPicked(id));
      return true;
    }
    if ((!_autoBest && !AppSettings.autoSourceSwap.value) || _bestRest.isEmpty || _bestTries >= 4) return false;
    final candidates = [for (final p in _bestRest) if (!ReportedBadStreams.isBad(p.stream)) p];
    if (candidates.isEmpty) {
      _bestRest = const [];
      return false;
    }
    if (like != null && like.isNotEmpty) {
      int rank(String q) => const {'4K': 5, '1440p': 4, '1080p': 3, '720p': 2, '480p': 1}[q] ?? 0;
      final want = rank(like);
      if (want > 0) {
        final order = {for (var i = 0; i < candidates.length; i++) candidates[i]: i};
        int away(AddonPick p) => p.stream.qualityRank == 0 ? 9 : (p.stream.qualityRank - want).abs();
        candidates.sort((a, b) => away(a) != away(b) ? away(a).compareTo(away(b)) : order[a]!.compareTo(order[b]!));
      }
    }
    _bestTries++;
    _pick = candidates.first;
    _bestRest = candidates.sublist(1);
    setState(() {
      _error = null;
      _loadingSources = true;
      _loadNote = "That one didn't play. Trying the next source…";
    });
    unawaited(_loadPicked(id));
    return true;
  }

  void _autoSwapFromStall(int id) {
    if (!mounted || id != _loadId || _reopening) return;
    unawaited(_swapAway(id, stalled: true));
  }

  String get _swapQuality {
    if (_videoW > 0) return qualityLabel(_videoW, _videoH);
    final l = _playingLink;
    if (_pick == null && l != null) return l.quality;
    return _pick?.stream.quality ?? (_sources.isEmpty ? '' : _sources[_source].quality);
  }

  String? _swapFetchedFor;

  Future<bool> _swapAway(int id, {required bool stalled}) async {
    if (!mounted || id != _loadId || _reopening || !AppSettings.autoSourceSwap.value) return false;
    final like = _swapQuality;
    final label = like.isEmpty || like == 'Auto' || like == 'SD' ? 'another source' : 'another $like source';
    void say() {
      if (!mounted) return;
      showToast(
        context,
        Text(stalled ? 'Source stalled · switching to $label…' : "Source didn't start · switching to $label…", style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        icon: Icons.swap_horiz_rounded,
      );
    }

    final pick = _pick;
    if (pick != null) {
      if (_torrent != null) return false;
      final ep = _ep, key = '${ep?.season}/${ep?.number}';
      if (_bestRest.isEmpty && _swapFetchedFor != key) {
        _swapFetchedFor = key;
        final found = await _findBest(ep, like: pick);
        if (!mounted || id != _loadId) return false;
        bool same(AddonStream a, AddonStream b) => a.url == b.url && a.infoHash == b.infoHash && a.fileIdx == b.fileIdx && a.addon.id == b.addon.id;
        _bestRest = [for (final p in found) if (!same(p.stream, pick.stream)) p];
      }
      final at = _position.value;
      if (!_nextBest(id, like: like)) return false;
      _resumeOverride = stalled && at > const Duration(seconds: 5) ? at : null;
      say();
      return true;
    }
    final session = _session, l = _playingLink, seq = _openSeq;
    if (!_films || session == null || l == null || _sources.isEmpty || _source >= _sources.length || l.stream != _sources[_source]) return false;
    final at = _position.value;
    session.giveUp(l, wholeSource: stalled);
    say();
    setState(() {
      _error = null;
      _failure = null;
      _loadingSources = true;
      _loadNote = stalled ? 'That one stalled. Trying $label…' : "That one didn't start. Trying $label…";
    });
    bool stop() => !mounted || id != _loadId || seq != _openSeq;
    final next = await session.firstHitLike(after: l, quality: like, stop: stop);
    if (!mounted || id != _loadId) return true;
    if (next == null || stop()) {
      setState(() {
        _loadingSources = false;
        _loadNote = null;
      });
      return false;
    }
    _resumeOverride = stalled && at > const Duration(seconds: 5) ? at : null;
    setState(() => _loadNote = null);
    await _playLink(next);
    return true;
  }

  void _reportBadCurrentSource() {
    final id = _loadId;
    final currentPick = _pick;
    if (currentPick != null) {
      ReportedBadStreams.report(currentPick.stream);
      _resumeOverride = _position.value > const Duration(seconds: 5) ? _position.value : null;
      if (_nextBest(id)) {
        showToast(context, const Text('Flagged bad source · switching to next…', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.flag_rounded);
        return;
      }
      if (!widget.embedded) {
        setState(() {
          _panel = false;
          _sourcesOverlay = true;
        });
        showToast(context, const Text('Flagged bad source · choose another source', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.flag_rounded);
      }
      return;
    }
    if (_films && _sources.isNotEmpty && _source < _sources.length) {
      unawaited(_moveOn(_sources[_source], _openSeq, id, busy: true));
    }
  }

  void _toSources(PlayerEpisode? ep) {
    if (widget.embedded) return;
    if (widget.mini) {
      showToast(
        context,
        Text(
          "Couldn't find a source for ${ep == null ? widget.media.title : episodeLabel(ep.season, ep.number)}",
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        icon: Icons.error_outline_rounded,
      );
      widget.onClose?.call();
      return;
    }
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      settings: const RouteSettings(name: SourcesPage.route),
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (_, _, _) => SourcesPage(media: widget.media, episode: ep, runtime: widget.runtime, anime: widget.anime),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  Future<void> _loadPicked(int id, {bool viaNext = false}) async {
    final ep = _ep;
    var pick = _pick!;
    final t = pick.target;
    if (ep != null && (t.episode != ep.number || (!t.anime && t.season != ep.season))) {
      AddonPick? next;
      if (viaNext && _playsBest) {
        setState(() => _loadNote = 'Finding the best source…');
        final found = await _findBest(ep, like: pick);
        if (!mounted || id != _loadId) return;
        _loadNote = null;
        if (found.isNotEmpty) {
          _useBest(found);
          next = found.first;
        }
      }
      if (next == null) {
        next = await Addons.follow(pick, ep.season, ep.number);
        if (!mounted || id != _loadId) return;
        _bestPicked = false;
        _bestRest = const [];
      }
      if (next == null) return _toSources(ep);
      pick = _pick = next;
    } else if (!_bestPicked && pick.rest.isNotEmpty) {
      _bestRest = [for (final s in pick.rest) AddonPick(s, t)];
      _bestTries = 0;
    }
    if (pick.stream.findHere) {
      final ref = pick.stream.plugin!;
      _againRest = const [];
      setState(() => _loadNote = "Finding the host's stream with ${ref.name}…");
      final found = await Addons.pluginAgain(pick);
      if (!mounted || id != _loadId) return;
      if (found.isEmpty) {
        setState(() {
          _loadNote = null;
          _loadingSources = false;
          _error = "${ref.name} found nothing for this on your device. Ask the host to pick another source.";
        });
        return;
      }
      pick = _pick = found.first;
      _againRest = found.sublist(1);
      _againTries = 0;
    }
    final was = _torrent;
    if (was != null && was != pick.stream.infoHash) {
      _torrent = null;
      unawaited(Torrents.release(was));
    }
    if (!pick.stream.usenet) _releaseUsenet();
    if (pick.stream.torrent && AppSettings.disableTorrentDebrid.value) {
      setState(() {
        _loadingSources = false;
        _error = 'Torrent and Debrid sources are disabled in Privacy settings.';
      });
      return;
    }
    final viaDebrid = pick.stream.torrent && Debrid.active;
    if (pick.stream.torrent && !viaDebrid && !await allowP2p(context)) {
      if (!mounted || id != _loadId) return;
      setState(() {
        _loadingSources = false;
        _error = 'P2P streaming is off. Pick another source.';
      });
      return;
    }
    if (!mounted || id != _loadId) return;
    final StreamSource src;
    if (viaDebrid) {
      final st = pick.stream;
      setState(() => _loadNote = 'Getting it from ${Debrid.name}…');
      try {
        final f = await Debrid.resolve(st, season: widget.anime != null ? null : ep?.season, episode: ep?.number, episodeTitle: ep?.name);
        if (!mounted || id != _loadId) return;
        unawaited(Torrents.forgetPrepared());
        _loadNote = null;
        src = StreamSource(url: f.downloadUrl, server: st.addon.name, quality: st.quality, referrer: '', userAgent: '', hls: false);
      } catch (e) {
        if (!mounted || id != _loadId) return;
        if (_nextBest(id)) return;
        final why = '$e'.replaceFirst(RegExp(r'^\w*Exception[^:]*:\s*'), '').trim();
        setState(() {
          _loadNote = null;
          _loadingSources = false;
          _error = "${Debrid.name} couldn't get this one${why.isEmpty || why.length > 140 ? '' : ': $why'}. Try another source.";
        });
        return;
      }
    } else if (pick.stream.torrent) {
      final st = pick.stream;
      _watchTorrent(st.infoHash!);
      setState(() => _torrentNote = 'Finding peers…');
      try {
        final url = await Torrents.open(
          st.infoHash!,
          fileIdx: st.fileIdx,
          filename: st.filename,
          trackers: st.trackers,
          title: st.release,
          season: widget.anime != null ? null : ep?.season,
          episode: ep?.number,
          episodeTitle: ep?.name,
        );
        if (!mounted || id != _loadId) return;
        unawaited(_torrentSubtitles(st.infoHash!, id));
        unawaited(Torrents.forgetPrepared());
        src = StreamSource(url: url, server: st.addon.name, quality: st.quality, referrer: '', userAgent: '', hls: false);
      } catch (e) {
        if (!mounted || id != _loadId) return;
        if (_nextBest(id)) return;
        setState(() {
          _loadingSources = false;
          _error = e is EpisodeNotInTorrent
              ? "This torrent doesn't have that episode. Try another source."
              : 'No peers for this torrent right now. Try another source.';
        });
        return;
      }
    } else if (pick.stream.usenet) {
      final opened = await _openUsenet(id, ep);
      if (opened == null) return;
      src = opened;
    } else {
      src = Addons.sourceOf(pick);
    }
    if (widget.anime == null && widget.media.tmdbKnown && !widget.media.isAddon && (!widget.media.isTv || ep != null)) {
      fetchSegments(tmdbId: widget.media.id, season: ep?.season, episode: ep?.number).then((s) {
        if (mounted && id == _loadId) setState(() => _segments = s);
      });
    }
    setState(() {
      _sources = [src];
      _source = 0;
      _loadingSources = false;
      _loadNote = null;
      _serverState[src.server] = _Srv.ready;
    });
    await _playSource(src, at: _resumeAt);
    if (!mounted || id != _loadId) return;
    if (widget.anime != null) {
      _fetchAddonSubs(id);
      _useAnimeExtras(src, id);
    } else {
      _loadSubtitles(id, await _filmSubtitles(ep));
    }
  }


  Future<StreamSource?> _openUsenet(int id, PlayerEpisode? ep) async {
    final goesOn = _usenetGoesOn && _usenetFallback != null;
    _usenetGoesOn = false;
    final fb = goesOn ? _usenetFallback! : (_usenetFallback = UsenetFallback.take(_pick!.stream));
    var pick = _pick!;
    var first = !goesOn;
    while (true) {
      final st = pick.stream;
      setState(() => _loadNote = first ? 'Opening Usenet stream…' : fb.nextMessage());
      final clock = Stopwatch()..start();
      final trace = UsenetStartupTrace();
      try {
        final session = await UsenetPlay.open(st, season: widget.anime != null ? null : ep?.season, episode: ep?.number, allowance: fb.allowance(initial: first), trace: trace);
        if (!mounted || id != _loadId || (!first && !fb.enabled)) {
          if (UsenetEngine.instance.owned == session.id) unawaited(UsenetEngine.instance.release(session.id));
          if (mounted && id == _loadId) {
            setState(() {
              _loadNote = null;
              _loadingSources = false;
              _error = 'No more working Usenet releases. Pick another source.\n${fb.failureMessage}';
            });
          }
          return null;
        }
        fb.opened(clock.elapsed);
        _usenet = session;
        _usenetFrame = false;
        _usenetTrace = trace
          ..mark('resolved')
          ..mark('prepare');
        _pick = pick;
        unawaited(_usenetSubtitles(session, id));
        return StreamSource(url: session.url, server: st.addon.name, quality: st.quality, referrer: '', userAgent: '', hls: false);
      } catch (e) {
        if (!mounted || id != _loadId) return null;
        fb.failed(st, e, clock.elapsed);
        final next = fb.next();
        if (next != null) {
          pick = AddonPick(next, pick.target);
          first = false;
          continue;
        }
        if (_nextBest(id)) return null;
        setState(() {
          _loadNote = null;
          _loadingSources = false;
          _error = _usenetWhy(e, fb);
        });
        return null;
      }
    }
  }

  static String _usenetWhy(Object e, UsenetFallback fb) {
    final why = UsenetPlay.explanation(e is UsenetEngineError ? e.kind : null);
    if (fb.attempts > 0) return 'No more working Usenet releases. Pick another source.\n${why ?? fb.failureMessage}';
    return why ?? '${UsenetPlay.shortReason(e).replaceAll(RegExp(r'[.\s]+$'), '')}. Try another source.';
  }

  Future<void> _usenetSubtitles(UsenetSession session, int id) async {
    if (session.subtitles.isEmpty || !mounted || id != _loadId) return;
    final tracks = <sub.SubtitleTrack>[
      for (final (i, f) in session.subtitles.indexed)
        sub.subtitleTrack(
          'usenet-$i',
          'Built in',
          sub.exactLanguage(f.lang) ?? (f.lang.isEmpty ? 'und' : f.lang),
          f.url,
          release: f.filename,
          format: _subFormat(f.filename),
        ),
    ];
    setState(() => _builtIn = [..._builtIn.where((t) => _isBuiltIn(t.url)), ...tracks]);
    _pickBuiltIn(id);
  }

  static String _subFormat(String name) {
    final ext = name.split('.').last.toLowerCase();
    return ext == 'ssa' ? 'ass' : ext;
  }

  bool get _onUsenet {
    final u = _usenet;
    if (u == null || _sources.isEmpty || _source >= _sources.length) return false;
    return _sources[_source].url == u.url;
  }

  void _usenetFirstFrame() {
    if (_usenetFrame || !_onUsenet) return;
    _usenetFrame = true;
    final s = _pick?.stream;
    if (s != null && s.usenet) UsenetPlay.played(s);
    final trace = _usenetTrace, session = _usenet;
    _usenetTrace = null;
    if (trace != null && session != null) unawaited(UsenetDiagnostics.instance.record(session, trace..mark('first_frame')));
  }

  Future<void> _usenetTrouble(pz.PlayerError e, {required bool ended}) async {
    final session = _usenet!, s = _pick?.stream, seq = _openSeq, id = _loadId;
    final d = await UsenetEngine.instance.diagnostics(session.id);
    if (!mounted || seq != _openSeq || id != _loadId || _usenet?.id != session.id) return;
    final kind = '${d?['streamFailure'] ?? ''}';
    if (s == null || !s.usenet || !UsenetPlay.permanentKinds.contains(kind)) {
      if (ended) await _playerFailed(e);
      return;
    }
    if (_usenetTrying) return;
    UsenetPlay.unplayable(s, kind);
    final fb = _usenetFallback;
    fb?.failed(s, UsenetEngineError('Usenet stream stopped', kind: kind, scope: kind.startsWith('provider') ? UsenetFailureScope.provider : UsenetFailureScope.source), Duration.zero);
    final next = fb?.next();
    if (next == null || _pick == null) {
      _startTimer?.cancel();
      setState(() {
        _error = UsenetPlay.explanation(kind) ?? 'This Usenet release stopped. Try another source.';
        _loadingSources = false;
        _loadNote = null;
        _buffering = false;
        _veil = false;
      });
      _poke();
      return;
    }
    _usenetTrying = true;
    _resumeOverride = _position.value > const Duration(seconds: 1) ? _position.value : _resumeAt;
    _pick = AddonPick(next, _pick!.target);
    _usenetGoesOn = true;
    final why = UsenetPlay.shortReason(UsenetEngineError('', kind: kind)).replaceAll(RegExp(r'[.\s]+$'), '');
    _switch('$why. Trying the next release…', () {});
    try {
      await _loadAndPlay();
    } finally {
      _usenetTrying = false;
    }
  }

  void _releaseUsenet() {
    final u = _usenet;
    _usenet = null;
    _usenetFrame = false;
    if (u != null && UsenetEngine.instance.owned == u.id) unawaited(UsenetEngine.instance.release(u.id));
  }


  final _animeStreams = <String, AnimeStream>{};

  List<({String name, String? audio, String? note})> get _servers => widget.server != null
      ? [(name: widget.server!.label, audio: null, note: widget.server!.note)]
      : _pick != null
      ? [
          (
            name: _pick!.stream.addon.name,
            audio: null,
            note: [?_pick!.stream.source, ?_pick!.stream.hdr, ?_pick!.stream.sizeLabel, if (_pick!.stream.cached) 'cached'].join(' · '),
          ),
        ]
      : widget.anime != null
      ? [for (final s in animeServersFor(widget.anime!.anime)) (name: s.name, audio: s.audio, note: s.note)]
      : [
          for (final l in _session?.links ?? const <FilmLink>[])
            if (l.source.scraper == null && l.state != FilmState.dead) (name: l.name, audio: l.audio, note: null),
        ];

  bool get _films => widget.server == null && _pick == null && widget.anime == null;

  List<MenuAudio> get _linkLanguages {
    final now = _playingLink, session = _session;
    if (!_films || now == null || session == null || now.source.scraper == null) return const [];
    final seen = <String>{?now.audio?.toLowerCase()};
    return [
      for (final l in session.links)
        if (l.source == now.source && l != now && l.audio != null && l.state != FilmState.dead && seen.add(l.audio!.toLowerCase()))
          MenuAudio(
            title: audioLabel(l.audio!),
            detail: [l.name, if (l.quality.isNotEmpty) l.quality, ?l.format].join(' · '),
            onTap: () => _tapLink(l),
          ),
    ];
  }

  List<MenuAudio> get _otherSourceLanguages {
    final now = _playingLink, session = _session;
    if (!_films || now == null || session == null) return const [];
    String? named(({String lang, String name}) t) {
      final code = t.lang.trim().toLowerCase();
      if (code.isNotEmpty && code != 'und' && code != 'mul') return sub.languageName(code);
      final n = t.name.trim();
      if (n.isEmpty || RegExp(r'^(audio|track|stereo|mono|default|main|original|surround|aac|ac3|eac3|dd)\b|^\d', caseSensitive: false).hasMatch(n)) return null;
      return n;
    }

    final have = {
      for (final t in _audioTracks) _audioName(t).toLowerCase(),
      for (final l in _linkLanguages) l.title.toLowerCase(),
    };
    final found = <String, List<FilmLink>>{};
    for (final s in session.sources) {
      for (final l in s.links) {
        if (l == now || l.state == FilmState.dead || (l.source == now.source && l.audio != null)) continue;
        final names = <String>{
          for (final t in l.tracks ?? const <({String lang, String name})>[]) ?named(t),
          if ((l.tracks?.isEmpty ?? true) && l.audio != null && audioLabel(l.audio!) == l.audio) l.audio!,
        };
        for (final n in names) {
          if (!have.contains(n.toLowerCase())) (found[n] ??= []).add(l);
        }
      }
    }
    int rank(FilmLink l) => l.state == FilmState.ready ? 0 : 1;
    return [
      for (final MapEntry(key: name, value: links) in (found.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
        () {
          final best = ([...links]..sort((a, b) => rank(a).compareTo(rank(b)))).first;
          final more = {for (final l in links) l.source}.length - 1;
          return MenuAudio(
            title: name,
            detail: [best.source.name, if (best.source.scraper == null || best.name.isNotEmpty) best.name, if (more > 0) 'and $more more ${more == 1 ? 'source' : 'sources'}'].join(' · '),
            onTap: () {
              _audioWanted = name;
              _audioSetFor = -1;
              _tapLink(best);
            },
          );
        }(),
    ];
  }

  String? get _searchNote {
    final session = _session;
    if (!_loadingSources || !_films || session == null) return null;
    final list = session.sources;
    if (_allAtOnce) {
      final done = list.where((s) => !s.isMovy && (s.state == FilmState.ready || s.state == FilmState.dead)).length;
      return 'Asking all ${list.length} sources at once  ·  $done answered';
    }
    for (var i = 0; i < list.length; i++) {
      final s = list[i];
      final l = s.links.where((l) => l.state == FilmState.trying).firstOrNull;
      if (s.state == FilmState.trying || l != null) {
        return 'Trying ${s.isMovy && l != null ? l.name : s.source.name}  ·  ${i + 1} of ${list.length}';
      }
    }
    return null;
  }

  Future<void> _loadAnime(int id) async {
    _fetchAddonSubs(id);
    final all = animeServersFor(widget.anime!.anime);
    final want = AppSettings.animeAudio.value;
    final dub = want.isNotEmpty && all.any((s) => s.audio == want);
    final order = [...all.where((s) => dub ? s.audio == want : s.audio == null), if (dub) ...all.where((s) => s.audio == null)];
    final first = Completer<StreamSource?>();
    final asked = <Future<void>>[];
    for (final server in order) {
      if (first.isCompleted || !mounted || id != _loadId || _userPicked) break;
      final f = _resolveAnime(server, id).then((s) {
        if (s != null && !first.isCompleted) first.complete(s);
      });
      asked.add(f);
      await Future.any([f, Future<void>.delayed(const Duration(milliseconds: 2500))]);
    }
    if (!first.isCompleted) {
      unawaited(Future.wait(asked).then((_) {
        if (!first.isCompleted) first.complete(null);
      }));
    }
    final found = await first.future;
    if (!mounted || id != _loadId || _userPicked) return;
    if (found == null) {
      setState(() {
        _loadingSources = false;
        _subsLoading = false;
        _error = 'No sources found';
      });
      return;
    }
    setState(() {
      _loadingSources = false;
      _source = _sources.indexOf(found);
    });
    await _playSource(found, at: _resumeAt);
    _useAnimeExtras(found, id);
  }

  Future<StreamSource?> _resolveAnime(AnimeServer server, int id) async {
    final have = _sources.where((s) => s.server == server.name).firstOrNull;
    if (have != null) return have;
    setState(() => _serverState[server.name] = _Srv.loading);
    final found = await server.fetch(widget.anime!.anime, _ep?.number ?? 1);
    if (!mounted || id != _loadId) return null;
    setState(() {
      _serverState[server.name] = found == null ? _Srv.dead : _Srv.ready;
      if (found != null) {
        _sources.add(found.source);
        _animeStreams[server.name] = found;
      }
    });
    if (found != null && found.subtitles.isNotEmpty && _source >= 0 && _source < _sources.length) {
      _useAnimeExtras(_sources[_source], id);
    }
    return found?.source;
  }

  int _subsSweep = -1;

  Future<void> _sweepSubtitles(int id) async {
    final rest = [
      for (final s in animeServersFor(widget.anime!.anime))
        if (s.subtitles && !_animeStreams.containsKey(s.name) && _serverState[s.name] == null) s,
    ];
    await Future.wait(rest.map((s) => _resolveAnime(s, id)));
  }

  void _useAnimeExtras(StreamSource src, int id) {
    if (!mounted || id != _loadId) return;
    final s = _animeStreams[src.server];
    if (s != null) setState(() => _segments = s.segments);
    if (_subsSweep != id) {
      _subsSweep = id;
      unawaited(_sweepSubtitles(id));
    }
    final seen = <String>{};
    final all = <sub.SubtitleTrack>[];
    for (final name in [src.server, ..._animeStreams.keys.where((k) => k != src.server)]) {
      for (final t in _animeStreams[name]?.subtitles ?? const <sub.SubtitleTrack>[]) {
        if (seen.add(t.url)) all.add(t);
      }
    }
    for (final t in _addonSubs) {
      if (seen.add(t.url)) all.add(t);
    }
    for (final t in _siteSubs) {
      if (seen.add(t.url)) all.add(t);
    }
    _loadSubtitles(id, all);
  }

  Future<void> _pickAnime(AnimeServer server) async {
    if (_serverState[server.name] == _Srv.loading) return;
    final id = _loadId;
    _userPicked = true;
    AppSettings.animeAudio.set(server.audio ?? '');
    final found = await _resolveAnime(server, id);
    if (!mounted || id != _loadId) return;
    if (found == null) {
      showToast(
        context,
        Text("${server.name} doesn't have this one", style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        icon: Icons.error_outline_rounded,
      );
      return;
    }
    final i = _sources.indexOf(found);
    if (_loadingSources) {
      setState(() {
        _loadingSources = false;
        _error = null;
        _source = i;
      });
      await _playSource(found, at: _resumeAt);
      _useAnimeExtras(found, id);
    } else {
      _pickSource(i);
    }
  }

  void _pickNamed(String name) {
    if (widget.anime != null) {
      final s = animeServers.where((x) => x.name == name).firstOrNull;
      if (s != null) _pickAnime(s);
    } else {
      final l = _session?.links.where((x) => x.source.scraper == null && x.name == name).firstOrNull;
      if (l != null) _tapLink(l);
    }
  }

  void _animeNext() {
    final t = widget.anime!, ep = _ep;
    final n = (ep?.number ?? 1) + 1;
    if (ep == null || (t.episodes != null && n > t.episodes!)) {
      showToast(context, const Text("That's the latest episode", style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.check_rounded);
      return;
    }
    _saveProgress();
    _finishedOnMoving();
    _switch('Loading E$n', () {
      _ep = PlayerEpisode(season: 0, number: n, name: t.names[n]);
      _upNext = null;
      _episodes = false;
      _subOffset = 0;
    });
    _poke();
    _nextPressed = true;
    _loadAndPlay();
  }

  Future<void> _playLink(FilmLink l, {Duration? at}) async {
    final src = l.stream;
    if (src == null || !mounted) return;
    var i = _sources.indexOf(src);
    if (i < 0) {
      _sources.add(src);
      i = _sources.length - 1;
    }
    _playingLink = l;
    if (_loadingSources || i == _source) {
      setState(() {
        _loadingSources = false;
        _error = null;
        _source = i;
      });
      await _playSource(src, at: at ?? _resumeAt);
    } else {
      _pickSource(i);
    }
  }

  Future<void> _tapLink(FilmLink l) async {
    final session = _session;
    if (session == null || l == _playingLink) return;
    final id = _loadId;
    _userPicked = true;
    _startTimer?.cancel();
    _wanted = l;
    final src = await session.open(l);
    if (!mounted || id != _loadId || _wanted != l) return;
    _wanted = null;
    if (src == null) {
      final what = l.source.scraper == null ? l.name : '${l.name} on ${l.source.name}';
      final msg = l.format == 'DASH' && !session.dash ? "$what is DASH, which this player can't play" : "$what isn't playing this one";
      showToast(context, Text(msg, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      return;
    }
    await _playLink(l);
  }

  int _subsPicked = -1;

  void _loadSubtitles(int id, List<sub.SubtitleTrack> tracks) {
    try {
      if (!mounted || id != _loadId) return;
      setState(() {
        _subtitleTracks = _withStreamSubs(tracks);
        _subsLoading = false;
      });
      if (_restoreSub != null && !_subsChosen) {
        _resumeSubtitle(id);
      } else if (AppSettings.subtitlesEnabled && !_subsChosen && _subsPicked != id && _activeSubTrack?.provider != 'Built in') {
        final mine = sub.inLanguage(_subtitleTracks, sub.preferredLang());
        final pick = mine.where((t) => !t.translated).firstOrNull ?? mine.firstOrNull;
        if (pick != null) {
          _subsPicked = id;
          unawaited(_autoSubtitle(id, mine));
        } else if (_activeSubTrack == null && _subtitle != 'Off') {
          setState(() => _subtitle = 'Off');
        }
      }
    } catch (_) {}
  }

  Future<void> _autoSubtitle(int id, List<sub.SubtitleTrack> mine) async {
    final real = mine.where((t) => !t.translated).toList();
    final order = real.isNotEmpty ? real : mine.take(1).toList();
    sub.SubtitleTrack? first;
    var tried = 0;
    for (final t in order) {
      if (tried >= 5) break;
      if (_subFailed.contains(t.url)) continue;
      tried++;
      first ??= t;
      final seq = _subSeq;
      if (await _setSubtitleTrack(t, quiet: true)) return;
      if (!mounted || id != _loadId || _subsChosen || _subSeq != seq + 1) return;
      SubLog.line('  the automatic pick tries the next ${t.language} file');
    }
    if (first == null || !mounted || id != _loadId) return;
    showToast(
      context,
      Text(
        tried == 1 ? "Couldn't load ${first.language} subtitles from ${first.provider}. Try another." : "Couldn't load any of $tried ${first.language} subtitles. Try another.",
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: Icons.error_outline_rounded,
    );
  }

  List<sub.SubtitleTrack> _withStreamSubs(List<sub.SubtitleTrack> tracks) {
    final own = _sources.isEmpty || _source >= _sources.length ? const <sub.SubtitleTrack>[] : _sources[_source].subtitles;
    final rest = tracks.where((t) => !sub.fromStream(t));
    if (own.isEmpty && rest.length == tracks.length) return tracks;
    return [...own, ...rest];
  }

  Map<String, dynamic>? _restoreSub;

  Map<String, dynamic>? get _subMemo {
    final t = _activeSubTrack;
    if (t != null) {
      return {
        'id': t.id,
        'provider': t.provider,
        'lang': t.lang,
        'language': t.language,
        'release': t.release,
        'url': t.url,
        'format': t.format,
        if (t.translated) 'translated': true,
        if (_autoOffset != null && _autoOffset == _subOffset) 'autoSync': true,
      };
    }
    return _subsChosen ? const {'off': true} : null;
  }

  Future<void> _resumeSubtitle(int id) async {
    final r = _restoreSub;
    if (r == null) return;
    if (r['off'] == true) {
      _restoreSub = null;
      _subsChosen = true;
      await _setSubtitleTrack(null);
      return;
    }
    final url = '${r['url'] ?? ''}';
    if (url.isEmpty) {
      _restoreSub = null;
      return;
    }
    if (_isBuiltIn(url)) return;
    _restoreSub = null;
    final listed = _subtitleTracks.where((t) => t.url == url || (t.provider == r['provider'] && t.id == r['id'])).firstOrNull;
    final track = listed ??
        sub.SubtitleTrack(
          id: '${r['id'] ?? url}',
          provider: '${r['provider'] ?? 'Subtitles'}',
          lang: '${r['lang'] ?? 'und'}',
          language: '${r['language'] ?? 'Subtitles'}',
          release: '${r['release'] ?? ''}',
          url: url,
          format: '${r['format'] ?? 'srt'}',
          translated: r['translated'] == true,
        );
    _subsChosen = true;
    await _setSubtitleTrack(track);
    if (!mounted || id != _loadId || _activeSubTrack != null) return;
    _subsChosen = false;
    if (_subOffset != 0) {
      setState(() => _subOffset = 0);
      _applySubDelay();
    }
    _loadSubtitles(id, _subtitleTracks);
  }

  int _subSeq = 0;
  Timer? _subCheckTimer;
  Timer? _syncTimer;

  static String _secs(Duration d) => '${(d.inMilliseconds / 1000).toStringAsFixed(2)}s';

  Future<bool> _setSubtitleTrack(sub.SubtitleTrack? track, {bool quiet = false}) async {
    final seq = ++_subSeq;
    SubLog.line(track == null
        ? 'PICK off'
        : 'PICK ${track.language} · ${track.provider} · ${track.format}${track.translated ? ' · translated' : ''} · ${SubLog.clip(track.release, 50)} · ${SubLog.clip(track.url, 90)}');
    _embeddedSid = null;
    if (track != null && _isBuiltIn(track.url)) {
      final sid = track.url.substring(8);
      _subPath = null;
      _autoSyncLeaves();
      try {
        if (_notMpv) {
          final t = _player.state.tracks.subtitle.where((x) => x.id == sid).firstOrNull;
          if (t != null) await _player.selectSubtitleTrack(t);
        } else {
          await _player.command(['change-list', 'sub-files', 'clr', '']);
          await _player.setProperty('sid', sid);
        }
      } catch (e) {
        SubLog.line('  built-in #$sid FAILED: $e');
      }
      _embeddedSid = sid;
      if (mounted) setState(() { _activeSubTrack = track; _subtitle = track.language; _cues = const []; });
      unawaited(_checkSubs('after pick'));
      return true;
    }
    if (track == null) {
      _subPath = null;
      _autoSyncStop();
      if (!_notMpv && _secondarySubPath == null) {
        await _player.command(['change-list', 'sub-files', 'clr', '']);
        await _player.selectSubtitleTrack(pz.SubtitleTrack.off);
      } else if (!_notMpv) {
        await _player.setProperty('sid', 'no');
      } else {
        await _player.selectSubtitleTrack(pz.SubtitleTrack.off);
      }
      if (mounted) setState(() { _activeSubTrack = null; _subtitle = 'Off'; _cues = const []; });
      _syncTimer?.cancel();
      return true;
    }
    try {
      if (track.translated && !_subCache.containsKey(track.url) && mounted) {
        showToast(context, Text('Translating subtitles to ${track.language}…', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.translate_rounded);
      }
      final sw = Stopwatch()..start();
      final cached = _subCache.containsKey(track.url);
      final content = _subCache[track.url] ??= await sub.fetchSubtitleContent(track);
      if (seq != _subSeq || !mounted) {
        SubLog.line('  dropped: another subtitle was picked while this one loaded');
        return false;
      }
      final cues = parseCues(content);
      SubLog.line('  ${cached ? 'cached' : 'downloaded in ${sw.elapsedMilliseconds} ms'}: ${content.length} chars, ${cues.length} lines'
          '${cues.isEmpty ? '' : ' from ${cues.first.start.toStringAsFixed(1)}s to ${cues.last.end.toStringAsFixed(1)}s'}, starts "${SubLog.clip(content, 50)}"');
      if (cues.isEmpty) SubLog.line('  WARNING: no lines could be read from it');
      final path = await _writeSub(track, content);
      if (_autoOffsetFor != track.url && _autoOffset != null && (_subOffset - _autoOffset!).abs() < .01 && _subOffset != 0) {
        SubLog.line('  the ${_subOffset}s auto-sync set for the file before is taken off');
        _autoOffset = null;
        if (mounted) setState(() => _subOffset = 0);
        _applySubDelay();
      }
      _subPath = path;
      _subRetried = null;
      _subLooks = 0;
      final mpv = _player;
      if (_notMpv) {
        await mpv.addSubtitleFile(Uri.file(path).toString(), title: track.language, language: track.lang);
        SubLog.line('  handed to ${_tvPlayer ? "the TV's player" : 'Media3'}: ${path.split(Platform.pathSeparator).last}');
      } else {
        if (_secondarySubPath == null) await mpv.setProperty('sub-files', path);
        await mpv.command(['sub-add', path, 'select', track.language, track.lang]);
        SubLog.line('  handed to mpv: ${path.split(Platform.pathSeparator).last}');
        await _dropOtherSubs(path);
      }
      if (mounted) setState(() { _activeSubTrack = track; _subtitle = track.language; _cues = cues; });
      _autoSyncStart();
      _warnIfShort(cues);
      unawaited(_checkSubs('after pick'));
      if (SubLog.enabled) _syncTimer ??= Timer.periodic(const Duration(seconds: 8), (_) => _syncProbe());
      return true;
    } catch (e) {
      SubLog.line('  FAILED: $e');
      _subFailed.add(track.url);
      if (mounted && seq == _subSeq && !quiet) {
        showToast(
          context,
          Text("Couldn't load ${track.language} subtitles from ${track.provider}. Try another.", style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          icon: Icons.error_outline_rounded,
        );
      }
      return false;
    }
  }

  Future<void> _checkSubs(String why, {bool retried = false}) async {
    if (_notMpv) return _checkSubsMedia3(why);
    final mpv = _player;
    final path = _subPath;
    String norm(String x) => x.replaceAll('\\', '/').toLowerCase();
    try {
      Future<String> get(String name) async => (await mpv.getProperty(name)) ?? '';
      final n = int.tryParse(await get('track-list/count')) ?? 0;
      final rows = <String>[];
      String? ours;
      var oursOn = false;
      for (var i = 0; i < n; i++) {
        if (await get('track-list/$i/type') != 'sub') continue;
        final id = await get('track-list/$i/id');
        final ext = await get('track-list/$i/external') == 'yes';
        final file = await get('track-list/$i/external-filename');
        final on = await get('track-list/$i/selected') == 'yes';
        final lang = await get('track-list/$i/lang');
        final codec = await get('track-list/$i/codec');
        final def = await get('track-list/$i/default') == 'yes';
        rows.add('#$id${on ? '(on)' : ''} ${ext ? 'file ${file.split(RegExp(r'[\\/]')).last}' : 'in-stream${def ? ' default' : ''}'} $lang $codec');
        if (path != null && ext && norm(file) == norm(path)) {
          ours = id;
          if (on) oursOn = true;
        }
      }
      SubLog.line('CHECK ($why): sid=${await get('sid')} sub-delay=${await get('sub-delay')} visible=${await get('sub-visibility')} '
          'offset=$_offset yours=$_subOffset · ${rows.isEmpty ? 'no subtitle tracks' : rows.join(' | ')}');
      if (_embeddedSid != null) {
        if (await get('sid') != _embeddedSid) {
          SubLog.line('  FIX: built-in #$_embeddedSid was not on, selecting it');
          await mpv.setProperty('sid', _embeddedSid!);
        }
        return;
      }
      if (path == null) return;
      if (ours == null) {
        if (!retried) {
          _subCheckTimer?.cancel();
          _subCheckTimer = Timer(const Duration(milliseconds: 1500), () => _checkSubs('look again', retried: true));
          return;
        }
        SubLog.line('  FIX: your subtitle file was not loaded, adding it again');
        await mpv.command(['sub-add', path, 'select']);
      } else if (!oursOn) {
        SubLog.line('  FIX: your subtitle file was loaded but not on, selecting #$ours');
        await mpv.setProperty('sid', ours);
      }
    } catch (e) {
      SubLog.line('CHECK ($why) failed: $e');
    }
  }

  String? _subRetried;
  int _subLooks = 0;

  Future<void> _checkSubsMedia3(String why) async {
    try {
      final tracks = _player.state.tracks.subtitle;
      final on = _player.state.track.subtitle;
      final onId = on == null || on.id == 'no' ? null : on.id;
      SubLog.line('CHECK ($why, ${_tvPlayer ? 'the TV' : 'Media3'}${_player.mpvCore ? ' on mpv' : ''}): on=${onId ?? '-'} yours=${_embeddedSid ?? _subPath?.split(Platform.pathSeparator).last ?? '-'} '
          '· ${tracks.isEmpty ? 'no subtitle tracks' : tracks.map((t) => '#${t.id}${t.isExternal ? ' file' : ''} ${t.language ?? ''}').join(' | ')}');
      final sid = _embeddedSid;
      if (sid != null) {
        final t = tracks.where((x) => x.id == sid).firstOrNull;
        if (t != null && onId != sid) await _player.selectSubtitleTrack(t);
        return;
      }
      final path = _subPath;
      if (path == null) {
        if (onId != null && _activeSubTrack == null) await _player.selectSubtitleTrack(pz.SubtitleTrack.off);
        return;
      }
      if (tracks.isEmpty && _player.state.tracks.audio.isEmpty) return;
      final uri = Uri.file(path).toString();
      final name = path.split(Platform.pathSeparator).last;
      final ours = tracks.where((x) => x.isExternal && (x.uri == uri || (x.uri ?? '').endsWith(name))).firstOrNull;
      if (ours != null) {
        if (ours.id != onId) await _player.selectSubtitleTrack(ours);
      } else if (why == 'after pick' || (_buffering && _subLooks < 8)) {
        _subLooks++;
        _subCheckTimer?.cancel();
        _subCheckTimer = Timer(const Duration(milliseconds: 2500), () => _checkSubs('look again'));
      } else if (_subRetried != path) {
        _subRetried = path;
        SubLog.line('  FIX: your subtitle file was not loaded, handing it over again');
        await _player.addSubtitleFile(Uri.file(path).toString(), title: _activeSubTrack?.language, language: _activeSubTrack?.lang);
      }
    } catch (e) {
      SubLog.line('CHECK ($why) failed: $e');
    }
  }

  Future<void> _dropOtherSubs(String keep) async {
    final mpv = _player;
    String norm(String x) => x.replaceAll('\\', '/').toLowerCase();
    try {
      Future<String> get(String name) async => (await mpv.getProperty(name)) ?? '';
      final n = int.tryParse(await get('track-list/count')) ?? 0;
      final drop = <String>[];
      var kept = false;
      final keepSec = _secondarySubPath == null ? null : norm(_secondarySubPath!);
      for (var i = 0; i < n; i++) {
        if (await get('track-list/$i/type') != 'sub' || await get('track-list/$i/external') != 'yes') continue;
        final id = await get('track-list/$i/id');
        final fileNorm = norm(await get('track-list/$i/external-filename'));
        final mine = fileNorm == norm(keep) || (keepSec != null && fileNorm == keepSec);
        final on = await get('track-list/$i/selected') == 'yes';
        if (mine && (!kept || on) && !drop.contains(id)) {
          kept = true;
          continue;
        }
        drop.add(id);
      }
      for (final id in drop) {
        await mpv.command(['sub-remove', id]);
      }
      if (drop.isNotEmpty) SubLog.line('  removed old subtitle tracks ${drop.map((d) => '#$d').join(', ')}');
    } catch (e) {
      SubLog.line('  removing old tracks failed: $e');
    }
  }

  void _warnIfShort(List<SyncCue> cues) {
    final total = _duration.value.inMilliseconds / 1000;
    if (cues.isEmpty || total < 600) return;
    final end = cues.last.end;
    if (end >= total * .6) return;
    String clock(double s) => '${s ~/ 3600 > 0 ? '${s ~/ 3600}:' : ''}${((s % 3600) ~/ 60).toString().padLeft(s ~/ 3600 > 0 ? 2 : 1, '0')}:${(s % 60).floor().toString().padLeft(2, '0')}';
    SubLog.line('  WARNING: its lines end at ${end.toStringAsFixed(0)}s of a ${total.toStringAsFixed(0)}s video');
    if (!mounted) return;
    showToast(
      context,
      Text('These subtitles stop at ${clock(end)} of ${clock(total)}. They are probably for another video; try another.', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      icon: Icons.warning_amber_rounded,
    );
  }


  void _autoSyncStart() {
    if (_cameWithVideo(_activeSubTrack)) return _autoSyncLeaves();
    _autoSyncStop();
    if (!AppSettings.autoSyncSubtitles.value || _subPath == null || _cues.isEmpty) return;
    if (_subOffset != 0 && _subOffset != _autoOffset) return;
    final file = _syncFile = [for (final c in _cues) (c.start, c.end)];
    _syncSaid = false;
    _beforeSync = _subOffset;
    _syncSay('Getting ready to time this file…');
    if (!_notMpv) {
      _autoSync = AutoSync(file);
      _autoSyncUrl = _playUrl;
      _autoSyncLooked = 0;
    }
    unawaited(_autoSyncArm());
  }

  void _autoSyncLeaves() {
    _autoSyncStop();
    final its = _autoOffset != null && (_subOffset - _autoOffset!).abs() < .01;
    _autoOffset = null;
    if (!its || _subOffset == 0 || !mounted) return;
    SubLog.line('AUTO-SYNC leaves it alone: it came with the video (the ${_subOffset}s set for the file before is taken off)');
    setState(() => _subOffset = 0);
    _applySubDelay();
  }

  sub.SubtitleTrack? _autoSyncRef() {
    final want = _activeSubTrack?.lang;
    int rank(sub.SubtitleTrack t) =>
        (t.format == 'ass' ? 8 : 0) + (RegExp(r'\b(SDH|CC)\b').hasMatch(t.release) ? 4 : 0) + (t.lang == want ? 0 : (t.lang == 'en' ? 1 : 2));
    sub.SubtitleTrack? best;
    for (final t in _builtIn) {
      if (!t.url.startsWith('mpv-sid:') || t.release.contains('Forced')) continue;
      if (best == null || rank(t) < rank(best)) best = t;
    }
    return best;
  }

  Future<void> _autoSyncArm() async {
    final file = _syncFile;
    if (file == null) return;
    final src = _source < _sources.length ? _sources[_source] : null;
    if (src != null && !src.hls && _playUrl.isNotEmpty && _indexFor != _playUrl) {
      _indexFor = _playUrl;
      unawaited(_autoSyncFromIndex(_syncRun, _playUrl, src.headers, file));
    }
    if (src != null && src.hls) unawaited(_autoSyncByEar());
    if (_autoSync == null || _notMpv || _secondarySubTrack != null) return;
    final ref = _autoSyncRef();
    if (ref == null) return;
    if (_autoSyncUrl != _playUrl) {
      _autoSync = AutoSync(file);
      _autoSyncUrl = _playUrl;
      _autoSyncLooked = 0;
    }
    final sid = ref.url.substring('mpv-sid:'.length);
    if (sid == _autoSyncSid && _player.state.track.secondarySubtitle?.id == sid) return;
    _autoSyncSid = sid;
    if (_syncMap == null) _syncSay("Following the video's own subtitles as it plays…");
    SubLog.line('AUTO-SYNC listening to built-in #$sid (${ref.language}${ref.release.isEmpty ? '' : ' · ${ref.release}'}, ${ref.format})');
    try {
      await _player.setProperty('secondary-sub-visibility', 'no');
      await _player.setProperty('secondary-sub-delay', '0');
      if (_autoSyncSid != sid) return;
      await _player.setProperty('secondary-sid', sid);
    } catch (e) {
      SubLog.line('  AUTO-SYNC could not put it on: $e');
    }
  }

  Future<void> _autoSyncFromIndex(int run, String url, Map<String, String> headers, List<Span> file) async {
    if (_syncMap == null) _syncSay("Reading the video's own subtitles…");
    final tracks = await MkvSubtitleIndex.read(url, headers: headers);
    if (run != _syncRun || !mounted) return;
    final want = (_activeSubTrack?.lang ?? '').toLowerCase();
    bool same(String a, String b) => a.length >= 2 && b.length >= 2 && a.substring(0, 2) == b.substring(0, 2);
    int rank(MkvSubtitleTrack t) =>
        (t.codec.contains('ASS') || t.codec.contains('SSA') ? 8 : 0) +
        (t.hearingImpaired || RegExp(r'\b(SDH|CC)\b').hasMatch(t.name) ? 4 : 0) +
        (same(t.lang.toLowerCase(), want) ? 0 : (t.lang.toLowerCase().startsWith('en') ? 1 : 2));
    MkvSubtitleTrack? ref;
    for (final t in tracks ?? const <MkvSubtitleTrack>[]) {
      if (!t.text || t.forced || t.lines.length < 50) continue;
      if (ref == null || rank(t) < rank(ref)) ref = t;
    }
    if (ref == null) {
      SubLog.line('AUTO-SYNC no index of the video\'s own subtitles${tracks == null ? '' : ' (${tracks.length} subtitle tracks indexed)'}');
      return _autoSyncByEar();
    }
    final end = math.max(ref.lines.last.$2, _duration.value.inMilliseconds / 1000);
    final v = await fitInBackground(ref.lines, file, [(0, end + 1)], whole: true);
    if (run != _syncRun || !mounted) return;
    SubLog.line('AUTO-SYNC from the index ($ref): ${v.kind.name}: ${v.why}');
    if (v.kind != AutoSyncKind.fits) {
      if (_autoSyncSid != null) return _syncSay("Following the video's own subtitles as it plays…");
      return _syncSay("No clear match with the video's own subtitles. Try another file", done: true);
    }
    _stopListening();
    _follow(v.map!, by: "the video's own subtitles");
  }

  void _stopListening() {
    _autoSync = null;
    final sid = _autoSyncSid;
    _autoSyncSid = null;
    if (sid != null && !_notMpv) unawaited(_player.setProperty('secondary-sid', 'no').catchError((Object _) {}));
  }

  Future<void> _setSecondarySubtitleTrack(sub.SubtitleTrack? track) async {
    if (_notMpv) return;
    final mpv = _player;
    if (track == null) {
      _secondarySubPath = null;
      if (mounted) setState(() => _secondarySubTrack = null);
      try {
        await mpv.setProperty('secondary-sid', 'no');
        await mpv.setProperty('secondary-sub-visibility', 'no');
      } catch (_) {}
      return;
    }
    _stopListening();
    try {
      String sid;
      if (_isBuiltIn(track.url)) {
        sid = track.url.substring(8);
        _secondarySubPath = null;
      } else {
        final content = _subCache[track.url] ??= await sub.fetchSubtitleContent(track);
        final path = await _writeSub(track, content, opening: false);
        _secondarySubPath = path;
        await mpv.command(['sub-add', path, 'auto', track.language, track.lang]);
        final n = int.tryParse((await mpv.getProperty('track-list/count')) ?? '') ?? 0;
        final wantNorm = path.replaceAll('\\', '/').toLowerCase();
        String? found;
        for (var i = 0; i < n; i++) {
          if (await mpv.getProperty('track-list/$i/type') != 'sub') continue;
          final extFile = ((await mpv.getProperty('track-list/$i/external-filename')) ?? '').replaceAll('\\', '/').toLowerCase();
          if (extFile == wantNorm) {
            found = await mpv.getProperty('track-list/$i/id');
            break;
          }
        }
        if (found == null || found.isEmpty) throw StateError('Secondary track not registered');
        sid = found;
      }
      await mpv.setProperty('secondary-sub-visibility', 'yes');
      await mpv.setProperty('secondary-sid', sid);
      if (mounted) setState(() => _secondarySubTrack = track);
    } catch (_) {
      if (mounted) {
        showToast(context, Text("Couldn't load dual subtitle (${track.language}).", style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      }
    }
  }

  Future<String?> _systemSubtitlePicker() => Platform.isWindows
      ? const MethodChannel('vyse/folders').invokeMethod<String>('pickFile', {'title': 'Choose a subtitle file'})
      : const MethodChannel('vyse/files').invokeMethod<String>('pickSubtitle');

  Future<String?> _pickLocalSubtitlePath() async {
    try {
      if (Platform.isWindows) return await _systemSubtitlePicker();
      if (Platform.isMacOS) {
        final r = await Process.run('osascript', ['-e', 'POSIX path of (choose file of type {"srt","vtt","ass","ssa","sub"})']).timeout(const Duration(minutes: 2));
        final out = r.stdout.toString().trim();
        return out.isEmpty ? null : out;
      }
      if (Platform.isLinux) {
        final r = await Process.run('zenity', ['--file-selection', '--title=Select subtitle file', '--file-filter=Subtitles | *.srt *.vtt *.ass *.ssa *.sub']).timeout(const Duration(minutes: 2));
        final out = r.stdout.toString().trim();
        return out.isEmpty ? null : out;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _loadLocalSubtitle() async {
    String? picked;
    var asked = false;
    if (Platform.isWindows || Platform.isAndroid) {
      try {
        picked = await _systemSubtitlePicker();
        asked = true;
      } catch (e) {
        SubLog.line('LOCAL: no file picker here ($e), asking for a path');
      }
    }
    if (!asked) picked = await _askSubtitlePath();
    if (!mounted || picked == null || picked.isEmpty) return;
    final file = File(picked);
    if (!file.existsSync()) {
      showToast(context, const Text('Subtitle file not found at that path.', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      return;
    }
    SubLog.line('LOCAL: ${picked.split(RegExp(r'[\\/]')).last} (${file.lengthSync()} bytes)');
    final track = sub.localSubtitleTrack(picked);
    setState(() {
      if (!_subtitleTracks.any((t) => t.url == track.url)) {
        _subtitleTracks = [track, ..._subtitleTracks];
      }
      _subsChosen = true;
    });
    await _setSubtitleTrack(track);
  }

  Future<String?> _askSubtitlePath() async {
    final ctl = TextEditingController();
    final canBrowse = Platform.isWindows || Platform.isMacOS || Platform.isLinux;
    _typing = true;
    String? picked;
    try {
      picked = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: VesperColors.surfaceHi,
          title: const Text('Load local subtitle', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: ctl,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: const InputDecoration(
                    labelText: 'Subtitle file path (.srt, .vtt, .ass)',
                    labelStyle: TextStyle(color: Colors.white70),
                  ),
                ),
                if (canBrowse) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final path = await _pickLocalSubtitlePath();
                        if (path != null && ctx.mounted) ctl.text = path;
                      },
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: const Text('Browse…'),
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim().replaceAll('"', '')), child: const Text('Load')),
          ],
        ),
      );
    } finally {
      _typing = false;
      ctl.dispose();
    }
    return picked;
  }

  void _autoSyncSetting() {
    if (!mounted) return;
    if (AppSettings.autoSyncSubtitles.value) {
      if (_syncFile == null && _subPath != null && !_cameWithVideo(_activeSubTrack)) {
        _autoOffset = _subOffset;
        _autoOffsetFor = _activeSubTrack?.url;
        _autoSyncStart();
      }
    } else {
      final its = _autoOffset != null && (_subOffset - _autoOffset!).abs() < .01;
      _autoSyncStop();
      _autoOffset = null;
      if (its && _subOffset != 0) {
        _subOffset = 0;
        _applySubDelay();
      }
    }
    setState(() {});
  }

  String get _autoSyncNote {
    final on = AppSettings.autoSyncSubtitles.value;
    if (!on) return 'Lines them up with the video';
    if (_cameWithVideo(_activeSubTrack)) return 'Not for built-in subtitles: they came timed for this video';
    if (_subPath == null) return 'Pick a subtitle and it is lined up with the video';
    if (_subOffset != 0 && _subOffset != _autoOffset && _syncMap == null) return 'Your own timing comes first. Sync now to replace it';
    return _syncStatus ?? 'Lines them up with the video';
  }

  void _syncSay(String? s, {bool done = false}) {
    _syncStatus = s;
    _syncDone = done;
    if (mounted) setState(() {});
  }

  bool get _canSyncNow =>
      AppSettings.autoSyncSubtitles.value &&
      _subPath != null &&
      _cues.isNotEmpty &&
      !_cameWithVideo(_activeSubTrack) &&
      (_syncFile == null || _syncDone);

  void _syncNow() {
    if (!_canSyncNow) return;
    SubLog.line('AUTO-SYNC now (asked for)');
    if (_syncKey(_activeSubTrack) case final key?) SyncMemory.forget(key);
    _earGaveWayFor = null;
    _autoOffset = _subOffset;
    _autoOffsetFor = _activeSubTrack?.url;
    _autoSyncStart();
  }

  void _undoSync() {
    final back = _beforeSync;
    SubLog.line('AUTO-SYNC undone: back to ${back}s');
    if (_syncKey(_activeSubTrack) case final key?) SyncMemory.forget(key);
    _autoSyncStop();
    _autoOffset = null;
    _syncSay('Undone. Sync now to time it again', done: true);
    setState(() => _subOffset = back);
    _applySubDelay();
  }

  void _autoSyncStop() {
    _syncRun++;
    _checkTimer?.cancel();
    _syncDoubt = null;
    _syncFile = null;
    _syncMap = null;
    _indexFor = null;
    _ear.stop();
    _earFor = null;
    _syncStatus = null;
    _syncDone = false;
    _stopListening();
  }

  Future<void> _autoSyncByEar() async {
    final media = _lastOpened;
    if (_syncFile == null || media == null || _earFor == media.uri || _syncMap != null) return;
    _earFor = media.uri;
    final run = _syncRun;
    for (var i = 0; i < 90 && (!_started || _duration.value <= Duration.zero || _reopening); i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (run != _syncRun || !mounted) return;
    }
    if (!_started || _syncMap != null) return;
    if (!_notMpv && _autoSyncRef() != null) return;
    final key = _syncKey(_activeSubTrack);
    final remembered = key == null ? null : SyncMemory.recall(key);
    if (remembered != null) {
      SubLog.line('AUTO-SYNC remembered for this video and file: ${remembered.map}');
      return _follow(remembered.map, by: remembered.by, listened: _torrent == null && !_tvPlayer);
    }
    if (_torrent != null) {
      return _syncSay("Not for this torrent: it has no subtitles of its own to go by, and listening would slow its download", done: true);
    }
    if (_tvPlayer) return _syncSay("Not on this TV: its one player is busy showing the film", done: true);
    if (_earGaveWayFor == media.uri) return _syncSay('Stopped while the film loaded. Sync now to try again', done: true);
    final lines = spokenLines([for (final c in _cues) (c.start, c.end, c.text)]);
    final ear = await _earSource(media);
    if (run != _syncRun || !mounted) return;
    if (tooHeavyToHear(lines: ear.tall, tv: PlatformDetector.isTV())) {
      SubLog.line('AUTO-SYNC by ear: not on a TV for a ${ear.tall}p stream with no smaller version (it would take from the film)');
      return _syncSay('Not on a TV for a ${ear.tall}p stream with no smaller version: listening would slow the film', done: true);
    }
    final (:url, :headers, :offset) = (url: ear.url, headers: ear.headers, offset: ear.offset);
    final spots = listenAt(lines, _duration.value.inMilliseconds / 1000, _position.value.inMilliseconds / 1000);
    SubLog.line('AUTO-SYNC by ear: listening at ${spots.map((s) => '${s.round()}s').join(', ')}${ear.lighter == null ? '' : ' (to the ${ear.lighter} version)'}');
    var whisper = await _whisperEngine();
    if (run != _syncRun || !mounted) return;
    var foreign = 0;
    final cues = [for (final c in _cues) (c.start, c.end, c.text)];
    final bridges = <String, List<(double, double, String)>?>{};
    final heard = <Heard>[];
    try {
      for (var k = 0; k < spots.length; k++) {
        _syncSay('Listening to the dialogue${whisper == null ? '' : ' and its words'} (${k + 1} of ${spots.length})…');
        _earAtWork = true;
        final h = await _ear.hear(url, headers, spots[k] - offset, whisper: whisper);
        _earAtWork = false;
        if (_earGaveWayFor == media.uri) return;
        if (run != _syncRun || !mounted || _syncMap != null) return;
        SubLog.line('  heard ${spots[k].round()}s: ${h == null ? 'nothing' : '${(h.speech.where((x) => x == 1).length / h.speech.length * 100).round()}% speech'}'
            '${h?.words == null ? '' : ', ${h!.words!.words.length} words (${h.words!.language})'}');
        if (h != null) heard.add(Heard(spots[k], h.speech, words: h.words == null ? null : _filmWords(h.words!, offset)));
        final spoken = h?.words?.language ?? '';
        if (whisper != null && spoken.length >= 2) {
          final l = spoken.substring(0, 2);
          final here = _subtitleTracks.any((t) => !t.translated && t.lang.toLowerCase().startsWith(l)) || (_activeSubTrack?.lang.toLowerCase().startsWith(l) ?? false);
          if (!here && ++foreign >= 2) {
            SubLog.line('  the sound is in $spoken, and no subtitle file is: listening for speech only');
            whisper = null;
          }
        }
        if (heard.length < 2 || (k != 1 && k != spots.length - 1)) continue;
        final said = [for (final x in heard) ?x.words];
        if (said.length >= 2) {
          final w = await fitToWordsInBackground(said, cues);
          if (run != _syncRun || !mounted) return;
          SubLog.line('AUTO-SYNC by the words: ${w.kind.name}: ${w.why}');
          if (w.kind == AutoSyncKind.fits) return _follow(w.map!, by: 'the words spoken', places: said.length, listened: true);
          final bridged = await _syncThroughBridge(run, said, cues, bridges);
          if (run != _syncRun || !mounted) return;
          if (bridged != null) return _follow(bridged.map, by: bridged.by, places: said.length, listened: true);
        }
        final v = await fitToSpeechInBackground(heard, lines);
        if (run != _syncRun || !mounted) return;
        SubLog.line('AUTO-SYNC by ear: ${v.kind.name}: ${v.why}');
        if (v.kind == AutoSyncKind.fits) return _follow(v.map!, by: 'the dialogue', places: heard.length, listened: true);
      }
      if (run == _syncRun && mounted && _syncMap == null) {
        if (heard.isNotEmpty && await _tryOtherFiles(run, heard)) return;
        if (run != _syncRun || !mounted) return;
        final heardIn = <String, int>{};
        for (final x in heard) {
          final l = x.words?.language ?? '';
          if (l.length >= 2) heardIn[l] = (heardIn[l] ?? 0) + 1;
        }
        final sound = heardIn.isEmpty ? null : (heardIn.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
        final mine = _activeSubTrack?.lang ?? '';
        final dub = sound != null && mine.length >= 2 && sound.substring(0, 2) != mine.substring(0, 2).toLowerCase();
        _syncSay(
          heard.isEmpty
              ? "Couldn't get the film's sound to listen to. Sync now to try again"
              : dub
              ? "No clear match: this stream's sound is in ${sub.languageName(sound)}, so a ${_activeSubTrack!.language} file timed for the original may not fit. Try another source"
              : 'No clear match with the dialogue. Try another file',
          done: true,
        );
      }
    } finally {
      _earAtWork = false;
      if (run == _syncRun && mounted) _ear.stop();
    }
  }

  void _earGivesWay() {
    _earAtWork = false;
    _earGaveWayFor = _lastOpened?.uri;
    _ear.stop();
    SubLog.line('AUTO-SYNC by ear: the film stopped to load, so the listening stops for this video');
    if (_syncMap == null) _syncSay('Stopped while the film loaded. Sync now to try again', done: true);
  }

  String? _syncKey(sub.SubtitleTrack? t) {
    final src = _sources.isEmpty || _source >= _sources.length ? null : _sources[_source];
    final length = _duration.value.inSeconds;
    if (t == null || src == null || length <= 0) return null;
    final m = widget.media;
    final server = src.server.replaceAll(RegExp(r'\s*\([^)]*\)\s*$'), '');
    return '${m.isTv ? 'tv' : 'movie'}:${m.addonId ?? ''}:${m.id}:${_ep?.season ?? ''}x${_ep?.number ?? ''}|$server|$length|${t.url}';
  }

  Future<bool> _tryOtherFiles(int run, List<Heard> heard) async {
    final active = _activeSubTrack;
    if (active == null) return false;
    final others = _subtitleTracks.where((t) => t.lang == active.lang && t.url != active.url && !t.translated && !_cameWithVideo(t)).take(5).toList();
    final said = [for (final x in heard) ?x.words];
    for (var i = 0; i < others.length; i++) {
      final t = others[i];
      _syncSay('No clear match for this file. Trying another ${active.language} file (${i + 1} of ${others.length})…');
      final List<SyncCue> cues;
      try {
        cues = parseCues(_subCache[t.url] ??= await sub.fetchSubtitleContent(t));
      } catch (_) {
        continue;
      }
      if (run != _syncRun || !mounted) return true;
      if (cues.length < 50) continue;
      final lines = [for (final c in cues) (c.start, c.end, c.text)];
      var v = said.length >= 2 ? await fitToWordsInBackground(said, lines) : const AutoSyncVerdict(AutoSyncKind.unclear);
      var by = 'the words spoken';
      if (v.kind != AutoSyncKind.fits) {
        v = await fitToSpeechInBackground(heard, spokenLines(lines));
        by = 'the dialogue';
      }
      if (run != _syncRun || !mounted) return true;
      SubLog.line('AUTO-SYNC another file (${t.provider} ${t.release}): ${v.kind.name}: ${v.why}');
      if (v.kind != AutoSyncKind.fits) continue;
      if (_syncKey(t) case final key?) SyncMemory.remember(key, v.map!, by);
      final name = t.release.isEmpty ? t.provider : t.release;
      if (_subsChosen) {
        _syncSay('No clear match for this file. Another ${active.language} file fits this video: $name', done: true);
        return true;
      }
      showToast(context, Text('Switched to a ${active.language} subtitle that fits this video', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.subtitles_rounded);
      unawaited(_setSubtitleTrack(t));
      return true;
    }
    return false;
  }

  Future<({SyncMap map, String by})?> _syncThroughBridge(
    int run,
    List<HeardWords> said,
    List<(double, double, String)> cues,
    Map<String, List<(double, double, String)>?> fetched,
  ) async {
    final count = <String, int>{};
    for (final w in said) {
      if (w.language.length >= 2) count[w.language] = (count[w.language] ?? 0) + 1;
    }
    if (count.isEmpty) return null;
    final spoken = (count.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    final active = _activeSubTrack;
    final bridges = _subtitleTracks
        .where((t) => t.url != active?.url && !t.translated && !_cameWithVideo(t) && t.lang.toLowerCase().startsWith(spoken.substring(0, 2)))
        .take(3)
        .toList();
    for (var i = 0; i < bridges.length; i++) {
      final t = bridges[i];
      final file = '${RegExp('^[AEIOU]').hasMatch(t.language) ? 'an' : 'a'} ${t.language} file';
      _syncSay('Timing it through $file (${i + 1} of ${bridges.length})…');
      if (!fetched.containsKey(t.url)) {
        try {
          fetched[t.url] = [for (final c in parseCues(_subCache[t.url] ??= await sub.fetchSubtitleContent(t))) (c.start, c.end, c.text)];
        } catch (_) {
          fetched[t.url] = null;
        }
      }
      if (run != _syncRun || !mounted) return null;
      final bridge = fetched[t.url];
      if (bridge == null || bridge.length < 50) continue;
      final v = await fitThroughBridgeInBackground(said, bridge, cues);
      if (run != _syncRun || !mounted) return null;
      SubLog.line('AUTO-SYNC through ${t.language} (${t.provider} ${t.release}): ${v.kind.name}: ${v.why}');
      if (v.kind == AutoSyncKind.fits) return (map: v.map!, by: 'the words spoken, through $file');
    }
    return null;
  }

  Future<({String url, Map<String, String> headers, double offset, int tall, String? lighter})> _earSource(pz.Media media) async {
    final src = _sources.isEmpty || _source >= _sources.length ? null : _sources[_source];
    final light = _variants.length > 1 ? StreamVariant.lightest(_variants) : null;
    if (src != null && light != null && light.url != _playUrl) {
      try {
        return (
          url: src.hls ? await StreamProxy.instance.wrap(light.url) : light.url,
          headers: src.hls ? const <String, String>{} : src.headers,
          offset: 0.0,
          tall: light.lines,
          lighter: light.label,
        );
      } catch (_) {}
    }
    return (url: media.uri, headers: media.headers ?? const <String, String>{}, offset: _offset, tall: StreamVariant.linesOf(qualityLabel(_videoW, _videoH)), lighter: null);
  }

  Future<WhisperEngine?> _whisperEngine() async {
    if (!AppSettings.subtitleSyncAi.value || !whisperOffered) return null;
    return _whisper ??= () async {
      final path = await WhisperModels.instance.find();
      return path == null ? null : WhisperEngine.open(path, WhisperModel.forDevice);
    }();
  }

  static HeardWords _filmWords(HeardWords w, double offset) => offset == 0
      ? w
      : HeardWords(w.start + offset, w.end + offset, [for (final x in w.words) SpokenWord(x.start + offset, x.end + offset, x.text, x.sure)], language: w.language);

  void _autoSyncHeard((double, double) line) {
    final a = _autoSync;
    if (a == null || _reopening) return;
    if (!AppSettings.autoSyncSubtitles.value) return _autoSyncStop();
    a.line(line.$1 + _offset, line.$2 + _offset);
    final every = a.lineCount < AutoSync.maxLines ? 8 : 40;
    if (_autoSyncBusy || a.lineCount < minLines || a.lineCount - _autoSyncLooked < every) return;
    _autoSyncLooked = a.lineCount;
    _autoSyncBusy = true;
    final run = _syncRun, heard = a.lineCount;
    fitInBackground(a.heard, a.file, a.played).then((v) {
      _autoSyncBusy = false;
      if (run != _syncRun || !mounted || _autoSync != a) return;
      SubLog.line('AUTO-SYNC as it plays: ${v.kind.name}: ${v.why}');
      if (v.kind == AutoSyncKind.fits) return _follow(v.map!, by: "the video's own subtitles");
      if (heard >= AutoSync.maxLines && _syncMap == null) {
        _stopListening();
        _syncSay("No clear match with the video's own subtitles. Try another file", done: true);
      }
    }, onError: (Object e) {
      _autoSyncBusy = false;
      SubLog.line('AUTO-SYNC failed: $e');
      if (run == _syncRun && _syncMap == null) _syncSay('Something went wrong timing it. Sync now to try again', done: true);
    });
  }

  void _follow(SyncMap m, {required String by, int places = 0, bool listened = false}) {
    _syncMap = m;
    _syncBy = by;
    _syncPlaces = places;
    _syncSayFit();
    _applySyncMap(_position.value.inMilliseconds / 1000);
    if (listened) {
      if (_syncKey(_activeSubTrack) case final key?) SyncMemory.remember(key, m, by);
      _syncAgreed = _position.value.inMilliseconds / 1000;
      _syncDoubt = null;
      _checkLater(_syncRun, const Duration(minutes: 3));
    }
  }

  void _syncSayFit() {
    final m = _syncMap;
    if (m == null) return;
    final shift = m.parts.last.$3;
    final how = m.simple ? ' (${shift >= 0 ? '+' : '−'}${shift.abs().toStringAsFixed(1)}s)' : ', all the way through';
    _syncSay('Synced by $_syncBy$how${_syncPlaces > 1 ? ', checked at $_syncPlaces places' : ''}', done: true);
  }

  void _checkLater(int run, Duration wait) {
    _checkTimer?.cancel();
    _checkTimer = Timer(wait, () => unawaited(_checkAhead(run)));
  }

  Future<void> _checkAhead(int run) async {
    final media = _lastOpened, m = _syncMap;
    if (run != _syncRun || !mounted || m == null || media == null || _earGaveWayFor == media.uri) return;
    if (!_playing || _reopening || _earAtWork) return _checkLater(run, const Duration(minutes: 1));
    final now = _position.value.inMilliseconds / 1000, end = _duration.value.inMilliseconds / 1000;
    double? at;
    for (var t = now + 20; t + 30 <= end && t < now + 600; t += 10) {
      final inside = _cues.where((c) {
        final (speed, shift) = m.partAt(t);
        final f = c.start * speed + shift;
        return f >= t && f <= t + 30;
      }).length;
      if (inside >= 6) {
        at = t;
        break;
      }
    }
    if (at == null) return _checkLater(run, const Duration(minutes: 5));
    final ear = await _earSource(media);
    if (run != _syncRun || !mounted || tooHeavyToHear(lines: ear.tall, tv: PlatformDetector.isTV())) return;
    final whisper = await _whisperEngine();
    _earAtWork = true;
    final h = await _ear.hear(ear.url, ear.headers, at - ear.offset, length: 30, whisper: whisper);
    _earAtWork = false;
    if (run != _syncRun || !mounted || _syncMap == null || _earGaveWayFor == media.uri) return;
    if (h == null) return _checkLater(run, const Duration(minutes: 5));
    final heard = Heard(at, h.speech, words: h.words == null ? null : _filmWords(h.words!, ear.offset));
    final cues = [for (final c in _cues) (c.start, c.end, c.text)];
    final local = heard.words != null ? checkWords(heard.words!, cues, m) ?? checkSpeech(heard, spokenLines(cues), m) : checkSpeech(heard, spokenLines(cues), m);
    final (speed, expected) = m.partAt(at);
    SubLog.line('AUTO-SYNC ahead at ${at.round()}s: ${local == null ? 'unclear' : 'shift ${local.toStringAsFixed(2)}s, the map has ${expected.toStringAsFixed(2)}s'}');
    if (local == null) return _checkLater(run, const Duration(minutes: 4));
    if ((local - expected).abs() <= .35) {
      _syncPlaces++;
      _syncAgreed = at + 30;
      _syncDoubt = null;
      _syncSayFit();
      return _checkLater(run, const Duration(minutes: 5));
    }
    final doubt = _syncDoubt;
    if (doubt == null || (doubt.$1 - local).abs() > .35) {
      _syncDoubt = (local, at);
      return _checkLater(run, const Duration(minutes: 1));
    }
    final from = (_syncAgreed + doubt.$2) / 2;
    SubLog.line('AUTO-SYNC ahead: a new part from ${from.round()}s, shift ${((local + doubt.$1) / 2).toStringAsFixed(2)}s');
    _syncMap = m.from(from, speed, (local + doubt.$1) / 2);
    if (_syncKey(_activeSubTrack) case final key?) SyncMemory.remember(key, _syncMap!, _syncBy);
    _syncPlaces += 2;
    _syncAgreed = at + 30;
    _syncDoubt = null;
    _syncSayFit();
    _applySyncMap(_position.value.inMilliseconds / 1000);
    _checkLater(run, const Duration(minutes: 5));
  }

  void _applySyncMap(double t) {
    final m = _syncMap;
    if (m == null || !mounted) return;
    final d = (m.delayAt(t) * 100).round() / 100;
    if ((d - _subOffset).abs() < .05) return;
    _autoOffset = d;
    _autoOffsetFor = _activeSubTrack?.url;
    setState(() => _subOffset = d);
    _applySubDelay();
    if (_syncSaid) return;
    _syncSaid = true;
    showToast(
      context,
      Text(
        m.simple ? 'Subtitles synced to the video (${d >= 0 ? '+' : '−'}${d.abs().toStringAsFixed(1)}s)' : 'Subtitles synced to the video, all the way through',
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      icon: Icons.subtitles_rounded,
    );
  }

  static String _plain(String s) => s.replaceAll(RegExp(r'<[^>]*>|\{[^}]*\}'), '').replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();

  Future<void> _syncProbe() async {
    if (_notMpv || !mounted || _subPath == null || _cues.isEmpty || !_started || !_playing || _reopening) return;
    try {
      final tp = double.tryParse(await _player.getProperty('time-pos') ?? '');
      if (tp == null) return;
      final shown = await _player.getProperty('sub-text') ?? '';
      final film = tp + _offset;
      final at = film - _subOffset;
      final want = _cues.where((c) => c.start <= at && at < c.end).map((c) => c.text).join(' / ');
      if (shown.trim().isEmpty && want.trim().isEmpty) return;
      final same = _plain(shown) == _plain(want) || (_plain(want).isNotEmpty && _plain(shown).contains(_plain(want)));
      var drift = '';
      if (!same && shown.trim().isNotEmpty) {
        final p = _plain(shown);
        SyncCue? best;
        for (final c in _cues) {
          if (_plain(c.text) == p && (best == null || (c.start - at).abs() < (best.start - at).abs())) best = c;
        }
        if (best != null) drift = ' · mpv is showing the line from ${best.start.toStringAsFixed(1)}s, ${(at - best.start).toStringAsFixed(1)}s off';
      }
      SubLog.line('SYNC film ${film.toStringAsFixed(1)}s (mpv ${tp.toStringAsFixed(1)} + offset ${_offset.toStringAsFixed(1)}): '
          'shows "${SubLog.clip(shown, 45)}" · file says "${SubLog.clip(want, 45)}"${same ? '' : '  <-- DIFFERENT$drift'}');
    } catch (_) {}
  }

  void _mpvLog(pz.PlayerLog l) {
    if (!SubLog.enabled) return;
    final t = l.text.trim();
    if (t.isEmpty) return;
    final level = l.level.name;
    final subby = l.prefix.contains('sub') || l.prefix.contains('ass') || RegExp(r'\b(Subs|subtitle|sub-|--sid)', caseSensitive: false).hasMatch(t);
    if (subby || level == 'warn' || level == 'error' || level == 'fatal') SubLog.line('mpv [${l.prefix}] $level: ${SubLog.clip(t, 200)}');
  }


  int _droppedAt = -1;
  final _droppedParts = <String>{};
  bool _passthroughGivenUp = false;

  void _watchForDroppedPart(pz.PlayerLog l) {
    if (l.prefix == 'tv-basic') {
      _editReport((r) => r.withTvBasicPlayer(l.text.trim()));
      SubLog.line("the TV's streaming player gave way to its basic player: ${l.text.trim()}");
      return;
    }
    final part = PlaybackFailure.droppedPart(
      error: l.level == pz.PlayerLogLevel.error || l.level == pz.PlayerLogLevel.fatal,
      prefix: l.prefix,
      text: l.text,
    );
    if (part == null || !mounted) return;
    if (_droppedAt != _openSeq) {
      _droppedAt = _openSeq;
      _droppedParts.clear();
    }
    if (!_droppedParts.add(part)) return;
    final track = _audioNow ?? _audioTracks.firstOrNull;
    _editReport((r) => r.withDropped(part, l.text.trim()));
    SubLog.line('mpv gave up the $part of this video: ${l.text.trim()}');
    unawaited(part == 'audio' ? _soundDropped(track) : _pictureDropped());
  }

  void _watchForBusyServer(pz.PlayerLog l) {
    if (l.prefix != 'server-busy' || !mounted) return;
    final line = l.text.trim();
    final secs = int.tryParse(RegExp(r'in (\d+) s').firstMatch(line)?[1] ?? '') ?? 30;
    SubLog.line('the server is busy: $line');
    _editReport((r) => r.withServerBusy(line));
    _switch('The server is busy · trying again in $secs s', () {}, hold: Duration(seconds: secs < 3 ? 3 : (secs > 65 ? 65 : secs)));
    final w = _watched;
    if (w != null && !_started) _watchStart(w.$1, w.$2, extra: Duration(seconds: secs + 5));
  }

  Future<void> _soundDropped(pz.AudioTrack? track) async {
    final seq = _openSeq;
    void say(String line) {
      if (!mounted || seq != _openSeq || widget.mini) return;
      showToast(
        context,
        Text(line, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        icon: Icons.volume_off_rounded,
      );
    }

    if (_player.audioPassthroughActive && !_passthroughGivenUp && !_notMpv) {
      _passthroughGivenUp = true;
      try {
        await _player.setAudioPassthrough(false);
        if (track != null && mounted && seq == _openSeq) await _player.selectAudioTrack(track);
      } catch (_) {}
      return say('This device would not take the sound untouched · decoding it here for now');
    }
    say("No sound: this device can't play this audio track · try another track or source");
  }

  Future<void> _pictureDropped() async {
    final seq = _openSeq;
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted || seq != _openSeq) return;
    String? vid;
    try {
      vid = await _player.getProperty('vid');
    } catch (_) {}
    if (!mounted || seq != _openSeq || (vid != null && vid != 'no')) return;
    const w = (title: 'No picture', why: "this device can't decode this video's picture", hint: 'Pick another source');
    _editReport((r) => r.withFailure('no picture'));
    setState(() {
      _failure = w;
      _error = PlaybackFailure.line(w);
      _veil = false;
    });
    _poke();
  }

  bool _gaveUp = false;
  ({String title, String why, String hint})? _failure;

  ({String title, String why, String hint})? get _failureNow {
    final f = _failure;
    return f != null && _error == PlaybackFailure.line(f) ? f : null;
  }

  void _onPlayerError(pz.PlayerError e) {
    if (e.cause == pz.PlayerError.videoTooBig && _stepDown(e)) return;
    final relay = RelayLog.instance;
    _editReport((r) => relay.used ? r.withFailure(e.message).withRelay(relay.line) : r.withFailure(e.message));
    final ended = _gaveUp ||
        const {pz.PlayerError.playerInitFailed, pz.PlayerError.serverHttp404, pz.PlayerError.serverHttp500, pz.PlayerError.audioOutputFailed}.contains(e.cause);
    _gaveUp = false;
    if (_onUsenet) {
      unawaited(_usenetTrouble(e, ended: ended));
      return;
    }
    if (ended) unawaited(_playerFailed(e));
  }

  Future<void> _playerFailed(pz.PlayerError e) async {
    if (!mounted) return;
    if (_timeline != null && _player.state.duration == Duration.zero) return;
    final seq = _openSeq, id = _loadId;
    final src = _sources.isEmpty || _source >= _sources.length ? null : _sources[_source];
    SubLog.line('the player gave the video up: ${PlaybackReport.scrub(e.message)}');
    if ((!_started || !_reportFrame) && src != null && await _moveOn(src, seq, id, busy: e.cause == pz.PlayerError.serverHttp429)) return;
    if (!mounted || seq != _openSeq || id != _loadId) return;
    final w = PlaybackFailure.words(
      e.message,
      cause: e.cause,
      started: _started,
      handOverOff: _media3 && !_player.mpvCore && !PlayerEngine.handOver,
      otherSources: widget.server == null,
    );
    _startTimer?.cancel();
    setState(() {
      _failure = w;
      _error = PlaybackFailure.line(w);
      _loadingSources = false;
      _loadNote = null;
      _buffering = false;
      _veil = false;
    });
    _poke();
  }

  Future<bool> _moveOn(StreamSource src, int seq, int id, {bool busy = false}) async {
    if (!mounted || seq != _openSeq || id != _loadId) return false;
    if (_userPicked && !(AppSettings.autoSourceSwap.value && _pick == null)) return false;
    if (_pick != null) return _nextBest(id);
    final session = _session, l = _playingLink;
    if (session == null || l == null || l.stream != src) return false;
    session.giveUp(l, wholeSource: busy);
    _userPicked = false;
    final at = _started ? _position.value : null;
    setState(() {
      _error = null;
      _failure = null;
      _loadingSources = true;
      _loadNote = "That one didn't play. Trying the next…";
    });
    bool stop() => !mounted || id != _loadId || seq != _openSeq || _userPicked;
    final next = await _carryOn(session, l, stop);
    if (!mounted || id != _loadId) return true;
    if (next == null || stop()) {
      setState(() {
        _loadingSources = false;
        _loadNote = null;
      });
      return _userPicked || seq != _openSeq;
    }
    setState(() => _loadNote = null);
    await _playLink(next, at: at);
    return true;
  }

  void _watchStart(StreamSource src, int seq, {Duration extra = Duration.zero}) {
    _startTimer?.cancel();
    _watched = null;
    if (_userPicked && !AppSettings.autoSourceSwap.value) return;
    _watched = (src, seq);
    final clip = UsenetEngine.instance.isEngineUrl(src.url) && RegExp(r'\.(m2ts|mts|ts)$', caseSensitive: false).hasMatch(Uri.tryParse(src.url)?.path ?? '');
    _startTimer = Timer(Duration(seconds: clip ? 90 : 25) + extra, () async {
      final session = _session, l = _playingLink, id = _loadId;
      if (!mounted || seq != _openSeq || _player.state.duration > Duration.zero) return;
      if (AppSettings.autoSourceSwap.value && (_pick != null || _films)) {
        await _swapAway(id, stalled: false);
        return;
      }
      if (session == null || l == null || l.stream != src || _userPicked) {
        return;
      }
      session.giveUp(l);
      bool stop() => !mounted || id != _loadId || seq != _openSeq || _userPicked;
      final next = await _carryOn(session, l, stop);
      if (next != null && !stop()) await _playLink(next);
    });
  }

  Future<FilmLink?> _carryOn(FilmSession session, FilmLink l, bool Function() stop) =>
      _allAtOnce ? _hitAll(session, stop, gather: false) : session.firstHit(after: l, stop: stop);

  Future<FilmLink?> _hitAll(FilmSession session, bool Function() stop, {bool gather = true}) {
    final want = AppSettings.preferredQuality.value;
    if (want == 'auto') return session.firstHitAll(stop: stop);
    return session.bestHitAll(stop: stop, lines: want == 'best' ? null : int.tryParse(want), wait: gather ? const Duration(seconds: 5) : Duration.zero);
  }


  final _report = ValueNotifier<PlaybackReport?>(null);
  final _reportClock = Stopwatch();
  bool _reportFrame = false;

  void _editReport(PlaybackReport Function(PlaybackReport r) change) {
    final r = _report.value;
    if (r == null || !mounted) return;
    final next = change(r);
    if (identical(next, r)) return;
    _report.value = next;
    unawaited(PlaybackReport.keep(next));
  }

  void _beginReport(StreamSource src) {
    final l = _films ? _playingLink : null;
    final addon = _pick?.stream.addon.name;
    final ep = _ep;
    _reportClock
      ..reset()
      ..start();
    _reportFrame = false;
    _saidLesser = false;
    _report.value = PlaybackReport.begin(
      title: ep == null ? widget.media.title : '${widget.media.title} · ${episodeLabel(ep.season, ep.number)}',
      source: l?.source.name ?? addon ?? widget.server?.label ?? src.server,
      link: _torrent != null
          ? 'Torrent'
          : _usenet?.url == src.url
          ? 'Usenet · ${_usenet!.filename}'
          : (l != null ? [l.name, l.quality, ?l.format].where((x) => x.isNotEmpty).join(' · ') : [if (addon != null || widget.server != null) src.server, src.quality].where((x) => x.isNotEmpty).toSet().join(' · ')),
      url: src.url,
      engine: _tvPlayer ? _player.playerType : (!_media3 ? 'mpv' : (_player.mpvCore ? 'mpv-kept' : 'media3')),
    );
    unawaited(PlaybackReport.keep(_report.value!));
    unawaited(PlaybackReport.device().then((caps) => _editReport((r) => r.withDevice(caps))));
  }

  void _reportFirstFrame() {
    if (_reportFrame || _report.value == null) return;
    _reportFrame = true;
    _editReport((r) => r.withFirstFrame(_reportClock.elapsedMilliseconds));
    unawaited(_refreshReport().then((_) => _sayLesser()));
  }

  bool _saidLesser = false;

  Future<void> _sayLesser({bool again = true}) async {
    if (!mounted || _saidLesser || widget.mini) return;
    final report = _report.value;
    if (report == null) return;
    final line = report.lesser;
    if (line == null) {
      if (!again || report.heard.isNotEmpty) return;
      final seq = _openSeq;
      await Future<void>.delayed(const Duration(seconds: 3));
      if (!mounted || seq != _openSeq) return;
      await _refreshReport();
      return _sayLesser(again: false);
    }
    _saidLesser = true;
    showToast(
      context,
      Text(line, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      icon: Icons.info_outline_rounded,
    );
  }

  static const _reportProperties = [
    'video-codec', 'video-params/w', 'video-params/h', 'video-params/gamma', 'video-bitrate', 'container-fps', 'hwdec-current',
    'audio-codec-name', 'audio-params/samplerate', 'audio-params/hr-channels', 'audio-params/format', 'audio-out-params/hr-channels',
    'current-tracks/audio/codec-profile',
    'current-tracks/audio/demux-channel-count', 'current-tracks/audio/demux-samplerate',
  ];

  Future<void> _refreshReport() async {
    if (_report.value == null) return;
    final u = _usenet;
    if (u != null && _onUsenet) {
      unawaited(UsenetEngine.instance.diagnostics(u.id).then((d) {
        if (d != null && mounted && _usenet?.id == u.id) _editReport((r) => r.withUsenet(UsenetPlay.liveFacts(u, d)));
      }));
    }
    final media3 = _media3 && !_player.mpvCore;
    Map<String, Object?> facts;
    try {
      facts = await _player.getStats();
      if (!media3 && facts['video-params/w'] == null && _player.mpvCore && _player.playerType != 'exoplayer') {
        facts = {
          for (final name in _reportProperties) name: await _player.getProperty(name),
          'dvSourceProfile': int.tryParse(await _player.getProperty('current-tracks/video/dolby-vision-profile') ?? ''),
        };
      }
    } catch (_) {
      facts = const {};
    }
    if (!mounted) return;
    final audio = _audioNow;
    final t = _activeSubTrack;
    _editReport((r) {
      r = _tvPlayer ? r.withTv(facts) : (media3 ? r.withMedia3(facts) : r.withMpv(facts));
      r = r.withSoundSettings(
        passthrough: AppSettings.audioPassthrough.value,
        decodeForced: AppSettings.volumeLevelling.value || AppSettings.audioChannels.value == 'stereo',
      );
      if (audio != null) r = r.withAudio(language: _audioName(audio), codec: audio.codec, channels: audio.channels, sampleRate: audio.sampleRate);
      return t == null
          ? r.withSubtitle()
          : r.withSubtitle(
              name: t.release.isEmpty ? t.language : t.release,
              language: t.language,
              origin: t.provider == 'Built in'
                  ? (_isBuiltIn(t.url) ? 'Inside the file' : (_onUsenet ? 'A file in the release' : 'A file in the torrent'))
                  : (t.translated ? '${t.provider}, translated' : t.provider),
            );
    });
  }

  static bool _isDashUrl(String url) {
    final u = Uri.tryParse(url);
    return u != null && (u.scheme == 'http' || u.scheme == 'https') && u.path.toLowerCase().endsWith('.mpd');
  }

  Future<void> _playSource(StreamSource src, {Duration? at}) async {
    AudioFocus.claim(this, _player.pause);
    setState(() {
      _error = null;
      _failure = null;
    });
    _beginReport(src);
    final resume = at != null && at > const Duration(seconds: 5) ? at : null;
    _seekBurst.cancel();
    _frozen.stop();
    if (resume != null) _holdAt(resume);
    _reopenTimer?.cancel();
    final seq = ++_openSeq;
    _watchStart(src, seq);
    _offset = 0;
    _fragmented = false;
    _timeline = null;
    _playUrl = src.url;
    setState(() {
      _variant = null;
      _variants = const [];
      _videoW = _videoH = 0;
      _displayTried = false;
      _thumbs?.dispose();
      _thumbs = null;
      _subtitleTracks = _withStreamSubs(_subtitleTracks);
    });
    if (src.thumbsVtt case final vttUrl?) {
      unawaited(SeekThumbTrack.load(vttUrl, headers: src.headers).then((t) {
        if (!mounted || src.url != _sources.elementAtOrNull(_source)?.url) {
          t?.dispose();
          return;
        }
        setState(() => _thumbs = t);
      }));
    }
    final files = [for (final q in src.qualities) StreamVariant(url: q.url, name: q.label)];
    final hd = files.indexWhere((v) => v.label == '1080p');
    final own = src.playsUrlFirst ? files.indexWhere((v) => v.url == src.url) : -1;
    final wanted = _preferredPick(files);
    final chosenFile = files.isEmpty ? null : (wanted ?? (own >= 0 ? own : (hd >= 0 ? hd : 0)));
    final entryUrl = chosenFile == null ? src.url : files[chosenFile].url;
    final proxyDash = !_notMpv && _isDashUrl(entryUrl);
    if (!src.hls && !proxyDash) {
      setState(() {
        _variants = files;
        _variant = chosenFile;
      });
      _playUrl = entryUrl;
      await _prepOpen();
      await _player.setProperty('network-timeout', _torrent != null ? '120' : '60');
      await _open(pz.Media(_playUrl, headers: src.headers, start: resume));
      return;
    }
    _playUrl = entryUrl;
    final proxy = StreamProxy.instance;
    if (proxyDash && (src.headers.isNotEmpty || src.referrer.isNotEmpty || src.userAgent.isNotEmpty)) {
      proxy.useHeaders(entryUrl, {
        if (src.userAgent.isNotEmpty) 'User-Agent': src.userAgent,
        if (src.referrer.isNotEmpty) 'Referer': src.referrer,
        ...src.headers,
      });
    }
    final listed = proxyDash && src.qualities.isEmpty
        ? await proxy.variants(entryUrl).catchError((Object _) => const <StreamVariant>[])
        : (src.qualities.isNotEmpty
            ? files
            : await proxy.variants(entryUrl).catchError((Object _) => const <StreamVariant>[]));
    if (!mounted || _playUrl != entryUrl) return;
    final variants = await DecodeCheck.playable(listed);
    if (!mounted || _playUrl != entryUrl) return;
    final hdVar = variants.indexWhere((v) => v.label == '1080p');
    final ownVar = src.playsUrlFirst ? variants.indexWhere((v) => v.url == src.url) : -1;
    final adaptive = _nativeHlsSeek && src.qualities.isEmpty && AppSettings.preferredQuality.value == 'best';
    var pick = adaptive ? null : (_preferredPick(variants) ?? (ownVar >= 0 ? ownVar : (hdVar >= 0 ? hdVar : (src.qualities.isNotEmpty ? 0 : null))));
    final mpvPicked = pick == null && variants.isNotEmpty && !_nativeHlsSeek;
    if (mpvPicked) pick = _mpvStart(variants);
    setState(() {
      _variants = variants;
      _variant = pick;
    });
    final url0 = pick == null ? entryUrl : (mpvPicked ? StreamProxy.narrow(entryUrl, variants[pick].url) : variants[pick].url);
    _playUrl = url0;
    final frag = !_nativeHlsSeek && await proxy.fragmentedStart(url0, 0).then((s) => s != null, onError: (Object _) => false);
    final tl = frag ? await proxy.timeline(url0).catchError((Object _) => null) : null;
    if (!mounted || _playUrl != url0 || seq != _openSeq) return;
    _timeline = tl;
    _fragmented = frag && tl == null;
    if (tl != null) {
      await _prepOpen();
      await _open(pz.Media(tl, start: resume));
      _watchTimeline(tl, seq);
    } else if (resume != null && frag) {
      final secs = resume.inMilliseconds / 1000;
      final start = await proxy.fragmentedStart(url0, secs) ?? 0;
      final url = await proxy.wrap(url0, from: secs);
      _reopens++;
      setState(() => _veil = true);
      _offset = start;
      try {
        await _prepOpen();
        await _open(pz.Media(url, start: Duration(milliseconds: ((secs - start) * 1000).round())));
      } finally {
        _reopens--;
      }
    } else {
      final url = await proxy.wrap(url0);
      await _prepOpen();
      await _open(pz.Media(url, start: resume));
    }
  }

  void _switch(String note, VoidCallback change, {Duration hold = const Duration(milliseconds: 2400)}) {
    setState(() {
      change();
      _note = note;
    });
    _noteTimer?.cancel();
    _noteTimer = Timer(hold, () {
      if (mounted) setState(() => _note = null);
    });
  }

  void _setSpeed(double raw, {bool announce = false}) {
    final clamped = raw.clamp(0.25, 8.0);
    final next = (clamped * 20).roundToDouble() / 20;
    setState(() => _speed = next);
    _player.setRate(next);
    if (announce && mounted) {
      showToast(context, Text('Speed ${_speedLabel(next)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.speed_rounded);
    }
  }

  void _openPanel([_Tab? tab]) {
    if (tvMenus) tab ??= _Tab.quality;
    setState(() {
      if (_panel && (tab == null || tab == _tab)) {
        _panel = false;
      } else {
        _panel = true;
        if (tab != null) _tab = tab;
      }
    });
    if (_panel && _tab == _Tab.audio && _films) unawaited(_session?.readAudios(skip: (l) => l == _playingLink));
    _poke();
  }

  Future<void> _toggleFullscreen() async {
    if (widget.embedded) return widget.onExpand?.call();
    if (!isDesktopNative) return;
    _fullscreen = !_fullscreen;
    await windowManager.setFullScreen(_fullscreen);
    if (mounted) setState(() {});
    if (_fullscreen) {
      _displayTried = false;
      unawaited(_maybeMatchDisplay());
    } else {
      unawaited(_display.restore());
    }
  }

  void _openSync() {
    setState(() {
      _panel = false;
      _episodes = false;
      _sync = true;
    });
  }

  void _toggleEpisodes() {
    if (_store == null) return;
    setState(() {
      _panel = false;
      _sync = false;
      _episodes = !_episodes;
    });
  }

  void _scheduleUpNext() {
    _nextInfo = null;
    _upNextDismissed = false;
    _endDismissed = false;
    _atEnd = false;
    final store = _store, ep = _ep;
    if (store == null || ep == null) return;
    store.after(ep).then((next) {
      if (mounted && _ep == ep && next != null && !next.upcoming) _nextInfo = next;
    }, onError: (Object _) {});
  }

  void _checkSegment(Duration p) {
    final d = _duration.value;
    if (d <= Duration.zero) return;
    Segment? now;
    for (final s in _segments) {
      if (_segDismissed.contains(s) || !s.covers(p, d) || !skipOffered(s.kind)) continue;
      if (s.kind == SegmentKind.credits && widget.media.isTv && _nextInfo != null) continue;
      now = s;
      break;
    }
    if (now != _segNow && mounted) setState(() => _segNow = now);
  }

  void _skipSegment() {
    final s = _segNow;
    if (s == null) return;
    setState(() {
      _segDismissed.add(s);
      _segNow = null;
    });
    final end = s.end;
    if (end == null || end >= _duration.value - const Duration(seconds: 2)) {
      if (s.kind == SegmentKind.credits && !widget.media.isTv && !widget.embedded) _leave();
      return;
    }
    _seek(end);
  }

  void _checkUpNext(Duration p) {
    final next = _nextInfo, d = _duration.value;
    if (next == null || d <= Duration.zero || _seekTarget != null) return;
    final ended = _atEnd || p >= d - const Duration(seconds: 1);
    final credits = _segments.where((s) => s.kind == SegmentKind.credits && s.start > d * .5).lastOrNull;
    final lead = Duration(milliseconds: (d.inMilliseconds * .04).round().clamp(30000, 90000));
    final inCredits = skipOffered(SegmentKind.credits) && (credits != null ? p >= credits.start : p >= d - lead);
    final show = ended && _autoNext ? !_endDismissed : inCredits && !_upNextDismissed;
    if (!ended && !inCredits) {
      _upNextDismissed = false;
      _endDismissed = false;
    }
    final card = show ? next : null;
    final atEnd = show && ended && _autoNext;
    if (!identical(card, _upNext) || atEnd != _upNextAtEnd) {
      setState(() {
        _upNext = card;
        _upNextAtEnd = atEnd;
      });
    }
  }

  void _goTo(EpisodeInfo e, {bool next = false}) {
    _saveProgress();
    if (next) _finishedOnMoving();
    _switch('Loading ${episodeLabel(e.season, e.number)}', () {
      _ep = e.toPlayer();
      _upNext = null;
      _episodes = false;
      _subOffset = 0;
    });
    _scheduleUpNext();
    _poke();
    _nextPressed = next;
    _loadAndPlay();
  }

  void _finishedOnMoving() {
    final ep = _ep, d = _duration.value, p = _position.value;
    if (ep == null || !_started || d <= Duration.zero) return;
    final lead = Duration(milliseconds: (d.inMilliseconds * .04).round().clamp(30000, 90000));
    final credits = _segments.where((s) => s.kind == SegmentKind.credits && s.start > d * .5).lastOrNull;
    final inCredits = _upNext != null || p >= (credits?.start ?? d - lead) || p.inMilliseconds >= d.inMilliseconds * WatchProgress.finishedAt;
    if (!inCredits) return;
    final server = widget.server;
    if (server != null) {
      server.progress(d, d, paused: true);
      return;
    }
    WatchProgress.markEpisodes(widget.media, [(season: ep.season, number: ep.number, name: ep.name, runtime: ep.runtime)], watched: true);
    final anime = widget.anime;
    if (anime != null) TrackerHub.animeEpisodeFinished(anime.anime, ep.number);
  }

  Future<void> _playNext() async {
    if (widget.anime != null && _store == null) return _animeNext();
    final store = _store, ep = _ep;
    if (store == null || ep == null) return;
    final next = await store.after(ep).catchError((Object _) => null);
    if (!mounted) return;
    if (next == null || next.upcoming) {
      showToast(context, const Text("That's the latest episode", style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.check_rounded);
    } else {
      _goTo(next, next: true);
    }
  }

  Future<void> _playPrevious() async {
    final store = _store, ep = _ep;
    if (store == null || ep == null) return;
    final prev = await store.before(ep).catchError((Object _) => null);
    if (!mounted) return;
    if (prev == null) {
      showToast(context, const Text("That's the first episode", style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.first_page_rounded);
    } else {
      _goTo(prev);
    }
  }

  void _back() {
    if (_sourcesOverlay) {
      setState(() => _sourcesOverlay = false);
      return;
    }
    if (_locked) {
      _setLocked(false);
    } else if (_episodes) {
      setState(() => _episodes = false);
    } else if (_sync) {
      setState(() => _sync = false);
    } else if (_panel) {
      setState(() => _panel = false);
    } else if (_fullscreen) {
      _toggleFullscreen();
    } else if (widget.embedded) {
      if (widget.expanded) widget.onExpand?.call();
    } else {
      _leave();
    }
  }

  void _leave() {
    if (widget.mini) return widget.onClose?.call();
    Navigator.of(context).maybePop();
  }

  void _minimize() {
    final go = widget.onMinimize;
    if (go == null || _locked || pz.Pip.active.value) return;
    if (_fullscreen) unawaited(_toggleFullscreen());
    setState(() => _panel = _sync = _episodes = _sourcesOverlay = false);
    _saveProgress();
    go();
  }

  Widget _miniView() {
    final next = _upNext;
    return Material(
      color: Colors.transparent,
      child: _MiniWindow(
        video: pz.VesperVideo(key: _videoKey, player: _player),
        cover: _veil ? const ColoredBox(color: Colors.black) : (_started ? null : RepaintBoundary(child: _Backdrop(media: widget.media))),
        busy: _loadingSources || _buffering,
        error: _error,
        playing: _playing,
        position: _position,
        duration: _duration,
        onTogglePause: _togglePause,
        onRestore: () => widget.onRestore?.call(),
        onClose: () => widget.onClose?.call(),
        next: next == null
            ? null
            : _MiniNext(
                key: ValueKey('${next.season}/${next.number}'),
                label: episodeLabel(next.season, next.number),
                auto: _upNextAtEnd,
                onPlay: () => _goTo(next, next: true),
              ),
      ),
    );
  }

  void _setLocked(bool locked) {
    _lockTimer?.cancel();
    _hide?.cancel();
    setState(() {
      _locked = locked;
      _chrome = !locked;
      _panel = false;
    });
    if (locked) {
      _flashUnlock();
    } else {
      _lockHint = false;
      _poke();
    }
  }

  void _flashUnlock() {
    _lockTimer?.cancel();
    setState(() => _lockHint = true);
    _lockTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _lockHint = false);
    });
  }

  bool get _canSwipe => _touch && !_locked && !_panel && !_sync && !_episodes && (!widget.embedded || widget.expanded);

  void _swipeStart(DragStartDetails d, double width) {
    _dragBrightness = d.localPosition.dx < width / 2;
    _swipeLevel = _volume;
    _showHud();
  }

  void _swipeUpdate(DragUpdateDetails d, double height) {
    final step = -d.delta.dy / (height * .7);
    if (_dragBrightness) {
      final b = ((_brightness ?? .5) + step).clamp(0.0, 1.0);
      _brightness = b;
      _brightnessChanged = true;
      ScreenBrightness.instance.setApplicationScreenBrightness(b).catchError((Object _) {});
    } else {
      final top = volumeTopOf(_player);
      _swipeLevel = (_swipeLevel + step * top).clamp(0.0, top);
      _volume = snapToFullVolume(_swipeLevel, top);
      _player.setVolume(_volume);
    }
    _showHud();
  }

  void _swipeEnd() {
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _hud = null);
    });
  }

  void _showHud() {
    _hudTimer?.cancel();
    setState(() {
      _hud = _dragBrightness ? 'brightness' : 'volume';
      _hudValue = _dragBrightness ? (_brightness ?? .5) : _volume;
    });
  }

  void _onFocusChange() {
    final typing = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (typing != _typing && mounted) setState(() => _typing = typing);
  }

  void _track({bool? playing}) {
    if (widget.server != null) return;
    final d = _duration.value;
    if (!_started || d <= Duration.zero) return;
    final ep = _ep;
    TrackerHub.playback(
      this,
      MediaRef.playing(widget.media, anime: widget.anime?.anime, season: ep?.season, episode: ep?.number),
      playing: playing ?? _playing,
      position: _position.value,
      duration: d,
    );
  }

  void _discord() {
    if (!DiscordStatus.here || !mounted || !_started) return;
    final m = widget.media, ep = _ep, server = widget.server != null;
    final tmdbPoster = !(m.posterPath ?? 'http').startsWith('http');
    DiscordStatus.video.show(
      this,
      NowWatching(
        title: m.title,
        year: m.year,
        image: server && !tmdbPoster ? null : discordImage(m.poster('w500')),
        link: server || !m.tmdbKnown && !m.anime ? null : m.tmdbUrl,
        show: m.isTv && ep != null,
        anime: m.anime || widget.anime != null,
        adult: widget.anime?.anime.isAdult ?? (m.anime && AppSettings.animeAdult.value),
        season: ep?.season,
        episode: ep?.number,
        episodeName: ep?.name,
        position: _position.value,
        duration: _duration.value,
        paused: !_playing,
        at: DateTime.now(),
      ),
    );
  }

  void _saveProgress() {
    _discord();
    if (!_started || _sources.isEmpty) return;
    final d = _duration.value;
    if (d <= Duration.zero) return;
    final server = widget.server;
    if (server != null) {
      server.progress(_position.value, d, paused: !_playing);
      _savedAt = DateTime.now();
      return;
    }
    final ep = _ep;
    WatchProgress.record(
      widget.media,
      position: _position.value,
      duration: d,
      season: ep?.season,
      episode: ep?.number,
      episodeName: ep?.name,
      subtitle: _subMemo,
      subDelay: _subMemo == null ? 0 : _subOffset,
      server: _films ? _playingLink?.partyKey : null,
    );
    _savedAt = DateTime.now();
    final anime = widget.anime;
    final n = ep?.number ?? (anime?.anime.isMovie == true ? 1 : null);
    if (anime != null && n != null && _position.value.inMilliseconds >= d.inMilliseconds * WatchProgress.finishedAt) {
      TrackerHub.animeEpisodeFinished(anime.anime, n);
    }
    _track();
  }

  void _togglePause() {
    if (!_playing) AudioFocus.claim(this, _player.pause);
    _player.playOrPause();
  }

  DateTime? _lastTap;
  bool _isDoubleTap() {
    final now = DateTime.now();
    final hit = _lastTap != null && now.difference(_lastTap!) < const Duration(milliseconds: 300);
    _lastTap = hit ? null : now;
    return hit;
  }

  int _tapSkip = 0;
  int _tapSkips = 0;
  Timer? _tapSkipTimer;
  int _touchSide = 0;
  DateTime? _touchAt;
  bool _chromeBeforeTaps = false;
  bool _held = false;

  void _pictureTap(double x, double width) {
    _keys.requestFocus();
    if (_locked) return _flashUnlock();
    if (_touch && _canSwipe) {
      final side = x < width / 2 ? -1 : 1;
      final now = DateTime.now();
      if (_tapSkip == side) return _skipByTap(side);
      final last = _touchAt;
      if (last != null && side == _touchSide && now.difference(last) < const Duration(milliseconds: 300)) {
        _touchAt = null;
        return _skipByTap(side);
      }
      _touchAt = now;
      _touchSide = side;
      _chromeBeforeTaps = _chrome;
    }
    if (_sync || _episodes) {
      setState(() => _sync = _episodes = false);
    } else if (!_touch && _isDoubleTap()) {
      _toggleFullscreen();
    } else if (_panel) {
      setState(() => _panel = false);
    } else if (_chrome) {
      setState(() => _chrome = false);
    } else {
      _poke();
    }
  }

  void _skipByTap(int side) {
    _seek(_position.value + Duration(seconds: AppSettings.seekSeconds.value * side));
    if (!_chromeBeforeTaps) _hide?.cancel();
    setState(() {
      _chrome = _chromeBeforeTaps;
      if (_tapSkip != side) _tapSkips = 0;
      _tapSkip = side;
      _tapSkips++;
    });
    if (_chromeBeforeTaps) _poke();
    _tapSkipTimer?.cancel();
    _tapSkipTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _tapSkip = _tapSkips = 0);
    });
  }

  void _holdStart() {
    if (!_canSwipe || _locked || !_playing) return;
    HapticFeedback.lightImpact();
    _player.setRate(2);
    setState(() => _held = true);
  }

  void _holdEnd() {
    if (!_held) return;
    _player.setRate(_speed);
    if (mounted) setState(() => _held = false);
  }


  void _poke() {
    if (_locked) return;
    _hide?.cancel();
    if (!_chrome) setState(() => _chrome = true);
    _hide = Timer(const Duration(seconds: 4), () {
      if (mounted && !_panel && !_sync && !_episodes && !_tileHeld) {
        setState(() => _chrome = false);
        _focusPicture();
      }
    });
  }

  String _value(_Tab t) => switch (t) {
    _Tab.sources => _sources.isEmpty ? 'Loading…' : [_nowQuality, _sources[_source].server].where((x) => x.isNotEmpty).join(' · '),
    _Tab.quality => _variant != null ? _variants[_variant!].label : (_variants.length > 1 ? 'Auto' : _nowQuality),
    _Tab.audio => _audioNow == null ? '' : _audioName(_audioNow!),
    _Tab.subtitles => _subOffset == 0 ? _subtitle : '$_subtitle · ${_subOffset > 0 ? '+' : ''}${_subOffset}s',
    _Tab.speed => _speedLabel(_speed),
    _Tab.more => [
        if (!_notMpv && !pz.Upscaler.chosen(AppSettings.upscaler.value).isOff) pz.Upscaler.chosen(AppSettings.upscaler.value).label,
        if (_shape != PictureShape.fit) _shape.label,
        if (_zoom != 100) '$_zoom%',
        if (_sleepMinutes != null) 'Sleep',
      ].join(' · '),
    _Tab.info => _report.value?.title ?? '',
  };

  @override
  Widget build(BuildContext context) {
    if (widget.mini) return _miniView();
    final size = MediaQuery.sizeOf(context);
    final phone = PlatformDetector.isMobile(context) && (Layout.isPhone(context) || (_touch && size.shortestSide < 600));
    final top = _fullscreen || (widget.embedded && (!widget.expanded || isDesktopNative)) ? 0.0 : Layout.windowChrome(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final side = phone ? 16.0 : 32.0;
    final showInfo = !widget.embedded || widget.expanded;
    final dockH = (phone ? 112.0 : 118.0) + bottomInset;
    final barH = dockH + (showInfo ? (phone ? 96.0 : 124.0) : 0);
    _panelOverDock = _panel && (size.height < 520 || tvMenus);
    if (_mpvSubtitles && size.height > 0) {
      final rest = SubtitleStyle.basePosition;
      _syncSubPos(rest);
    }
    final syncW = tvMenus || size.width < 640 ? size.width : (phone ? math.min(500.0, size.width * .62) : math.min(540.0, size.width * .5));
    final episodesW = tvMenus || size.width < 640 ? size.width : (phone ? math.min(460.0, size.width * .6) : math.min(560.0, math.max(400.0, size.width * .5)));

    if (_shape == PictureShape.stretch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final box = (_videoKey.currentContext?.findRenderObject() as RenderBox?)?.size;
        if (box != null && box != _shapeBox) unawaited(_applyShape());
      });
    }
    final dpadNow = InputModeTracker.isKeyboardMode(context);
    _picture.menuIs(_openMenu, returned: _poke);

    if (pz.Pip.active.value) return _pipView();
    return CallbackShortcuts(
      bindings: _typing
          ? {const SingleActivator(LogicalKeyboardKey.escape): _keys.requestFocus}
          : {
        if (!(_tile && dpadNow)) ...{
          const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _backKey,
          const SingleActivator(LogicalKeyboardKey.goBack, includeRepeats: false): _backKey,
          const SingleActivator(LogicalKeyboardKey.browserBack, includeRepeats: false): _backKey,
          const SingleActivator(LogicalKeyboardKey.gameButtonB, includeRepeats: false): _backKey,
        },
        const SingleActivator(LogicalKeyboardKey.mediaPlayPause, includeRepeats: false): _togglePause,
        const SingleActivator(LogicalKeyboardKey.mediaPlay, includeRepeats: false): () {
          if (!_playing) _togglePause();
        },
        const SingleActivator(LogicalKeyboardKey.mediaPause, includeRepeats: false): () {
          if (_playing) _togglePause();
        },
        const SingleActivator(LogicalKeyboardKey.mediaFastForward): () => _seek(_position.value + Duration(seconds: AppSettings.seekSeconds.value)),
        const SingleActivator(LogicalKeyboardKey.mediaSkipForward): () => _seek(_position.value + Duration(seconds: AppSettings.seekSeconds.value)),
        const SingleActivator(LogicalKeyboardKey.mediaRewind): () => _seek(_position.value - Duration(seconds: AppSettings.seekSeconds.value)),
        const SingleActivator(LogicalKeyboardKey.mediaSkipBackward): () => _seek(_position.value - Duration(seconds: AppSettings.seekSeconds.value)),
        const SingleActivator(LogicalKeyboardKey.mediaTrackNext, includeRepeats: false): _playNext,
        const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious, includeRepeats: false): _playPrevious,
        const SingleActivator(LogicalKeyboardKey.space): _togglePause,
        const SingleActivator(LogicalKeyboardKey.keyS): () => _openPanel(),
        const SingleActivator(LogicalKeyboardKey.keyC): () => _openPanel(_Tab.subtitles),
        const SingleActivator(LogicalKeyboardKey.keyF): _toggleFullscreen,
        const SingleActivator(LogicalKeyboardKey.keyE): _toggleEpisodes,
        const SingleActivator(LogicalKeyboardKey.keyN): _playNext,
        const SingleActivator(LogicalKeyboardKey.keyP): _playPrevious,
        const SingleActivator(LogicalKeyboardKey.keyA): () {
          _setShape(_shape.next, note: true);
          _poke();
        },
        const SingleActivator(LogicalKeyboardKey.keyL): () => _setLocked(!_locked),
        if (_pipOk) const SingleActivator(LogicalKeyboardKey.keyI, includeRepeats: false): _enterPip,
        const SingleActivator(LogicalKeyboardKey.keyM): _minimize,
        const SingleActivator(LogicalKeyboardKey.bracketLeft): () => _stepBrightness(-10),
        const SingleActivator(LogicalKeyboardKey.bracketRight): () => _stepBrightness(10),
        const SingleActivator(LogicalKeyboardKey.backslash): () => _stepBrightness(0),
        const SingleActivator(LogicalKeyboardKey.comma): () => _setSpeed(_speed - 0.05, announce: true),
        const SingleActivator(LogicalKeyboardKey.period): () => _setSpeed(_speed + 0.05, announce: true),
        if (_keys.hasPrimaryFocus) ...{
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _seek(_position.value - Duration(seconds: AppSettings.seekSeconds.value)),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => _seek(_position.value + Duration(seconds: AppSettings.seekSeconds.value)),
          const SingleActivator(LogicalKeyboardKey.arrowUp, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.arrowDown, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): _okOnPicture,
          const SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false): _okOnPicture,
          const SingleActivator(LogicalKeyboardKey.select, includeRepeats: false): _okOnPicture,
          const SingleActivator(LogicalKeyboardKey.gameButtonA, includeRepeats: false): _okOnPicture,
        },
      },
      child: Focus(
        focusNode: _keys,
        autofocus: !widget.embedded,
        child: FocusableWrapper(
         focusNode: _tileNode,
         canRequestFocus: _tile,
         onSelect: () {
           _keys.requestFocus();
           widget.onExpand?.call();
         },
         onFocusChange: (_) {
           if (mounted && _tile) _poke();
         },
         disableScale: true,
         borderRadius: 12,
         child: Material(
          color: Colors.transparent,
          child: MouseRegion(
            cursor: _chrome || _sync || _episodes ? MouseCursor.defer : SystemMouseCursors.none,
            onHover: (_) => _poke(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragStart: _canSwipe ? (d) => _swipeStart(d, size.width) : null,
              onVerticalDragUpdate: _canSwipe ? (d) => _swipeUpdate(d, size.height) : null,
              onVerticalDragEnd: _canSwipe ? (_) => _swipeEnd() : null,
              onTapUp: (d) => _pictureTap(d.localPosition.dx, size.width),
              onLongPressStart: _touch && _canSwipe ? (_) => _holdStart() : null,
              onLongPressEnd: _touch ? (_) => _holdEnd() : null,
              onLongPressCancel: _touch ? _holdEnd : null,
              child: Stack(children: [
                Positioned.fill(child: pz.VesperVideo(key: _videoKey, player: _player)),
                if (_notMpv && _pictureBrightness < 100)
                  Positioned.fill(child: IgnorePointer(child: ColoredBox(color: Colors.black.withValues(alpha: (100 - _pictureBrightness) / 100)))),
                if (_veil) const Positioned.fill(child: ColoredBox(color: Colors.black)),
                if (!_started)
                  Positioned.fill(child: RepaintBoundary(child: _Backdrop(media: widget.media))),
                if (_loadingSources || (_buffering && (!phone || !_chromeUp)))
                  Center(child: RepaintBoundary(child: _Spinner(note: _error ?? _note ?? _loadNote ?? (_torrent != null ? _torrentNote : _searchNote))))
                else if (_failureNow case final f? when !(phone && _chromeUp))
                  Center(child: RepaintBoundary(child: PlaybackProblem(title: f.title, why: f.why, hint: f.hint))),
                if (_tapSkip != 0)
                  Positioned(
                    top: 0,
                    bottom: 0,
                    left: _tapSkip < 0 ? side + 24 : null,
                    right: _tapSkip > 0 ? side + 24 : null,
                    child: Center(child: _SkipBadge(forward: _tapSkip > 0, seconds: _tapSkips * AppSettings.seekSeconds.value)),
                  ),
                if (_held) Positioned(top: top + 18, left: 0, right: 0, child: const Center(child: _FastBadge())),
                if (_warning case final w?)
                  Positioned(
                    left: side + 12 + MediaQuery.paddingOf(context).left,
                    top: top + (phone ? 70 : 104),
                    child: AnimatedOpacity(
                      opacity: _warningUp && !_panel && !_episodes && !_sync ? 1 : 0,
                      duration: const Duration(milliseconds: 450),
                      child: ContentWarningOverlay(warning: w, scale: tvMenus ? 1.3 : (phone ? .9 : 1)),
                    ),
                  ),
                _fade(
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: SizedBox(
                      height: barH + 120,
                      width: double.infinity,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [Color(0xE6000000), Color(0xA6000000), Color(0x00000000)],
                            stops: [0, .5, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                _fade(
                  const Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      height: 130,
                      width: double.infinity,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x8C000000), Color(0x00000000)]),
                        ),
                      ),
                    ),
                  ),
                ),
                if (!_mpvSubtitles)
                  Positioned.fill(
                    child: CaptionOverlay(
                      lines: _player.subText,
                      initial: _player.currentSubText,
                      pictureAspect: _shapeNow == PictureShape.fit && _zoom <= 100 && _videoW > 0 && _videoH > 0 ? _videoW / _videoH : null,
                      pictures: _tvPlayer ? _player.subPicture : null,
                      initialPicture: _player.currentSubPicture,
                      videoHeight: _videoH,
                    ),
                  ),
                if (_embeddedSid != null && _started)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ValueListenableBuilder<Duration>(
                        valueListenable: _position,
                        builder: (context, at, _) => at >= OpeningLine.length
                            ? const SizedBox.shrink()
                            : LayoutBuilder(
                                builder: (context, box) => CaptionOverlay.captionLines(OpeningLine.text, box.biggest, atTop: !AppSettings.subtitleTop.value),
                              ),
                      ),
                    ),
                  ),
                _fade(
                  Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(side - 10, top + (phone ? 10 : 18), side - 10, 0),
                      child: DpadRail(onEdge: _picture.toWindowBar, child: Row(children: [
                        if (!widget.embedded || widget.expanded) ...[
                          _IconBtn(icon: Icons.arrow_back_rounded, tooltip: widget.embedded ? 'Back to the room (Esc)' : 'Back (Esc)', onTap: _back),
                          const SizedBox(width: 8),
                        ],
                        if (widget.onMinimize != null)
                          _IconBtn(icon: Icons.keyboard_arrow_down_rounded, tooltip: 'Minimize: keep watching in a small window (M)', size: 28, onTap: _minimize),
                        const Spacer(),
                        if (_touch) _IconBtn(icon: Icons.lock_open_rounded, tooltip: 'Lock', onTap: () => _setLocked(true)),
                      ])),
                    ),
                  ),
                ),
                if (phone && !_loadingSources)
                  _fade(
                    Center(
                      child: _PhoneTransport(
                        paused: !_playing,
                        buffering: _buffering,
                        note: _error ?? _note,
                        onPause: _togglePause,
                        onSeek: _seek,
                        position: _position,
                      ),
                    ),
                  ),
                _fade(
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(side, 0, side, (phone ? 8 : 12) + bottomInset),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (showInfo) ...[
                            ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: phone ? double.infinity : size.width * .55),
                              child: NowPlaying(
                                title: widget.media.title,
                                logo: _logo,
                                episode: _ep == null ? null : '${episodeLabel(_ep!.season, _ep!.number)}${_ep!.name == null ? '' : '  ·  ${_ep!.name}'}',
                                source: _value(_Tab.sources),
                                addon: _pick?.stream.addon,
                                badges: _nowBadges,
                                phone: phone,
                                onSource: () => _openPanel(_Tab.sources),
                              ),
                            ),
                            SizedBox(height: phone ? 10 : 16),
                          ],
                          RailCaption(position: _position, duration: _duration, chapters: _chapters, rate: _speed),
                          PlayerRail(
                            position: _position,
                            duration: _duration,
                            buffered: _buffered,
                            chapters: _chapters,
                            marks: _segments,
                            thumbs: _thumbs,
                            onSeek: _seek,
                            seekSeconds: AppSettings.seekSeconds.value,
                          ),
                          if (phone)
                            PhoneTools(
                                subtitlesOn: _subtitle != 'Off',
                                onSubtitles: () => _openPanel(_Tab.subtitles),
                                onAudio: () => _openPanel(_Tab.audio),
                                onSpeed: () => _openPanel(_Tab.speed),
                                speedActive: _speed != 1.0,
                                onSettings: _openPanel,
                                onEpisodes: _store == null ? null : _toggleEpisodes,
                                onNext: _store == null && widget.anime == null ? null : _playNext,
                                onPrevious: _store == null ? null : _playPrevious,
                                shapeLabel: _shape == PictureShape.fit ? null : _shape.label,
                                onShape: () {
                                  _setShape(_shape.next, note: true);
                                  _poke();
                                },
                                landscape: size.width > size.height,
                                onRotate: _turnable ? _turn : null,
                              )
                          else if (tvMenus)
                            TvDock(
                              paused: !_playing,
                              subtitlesOn: _subtitle != 'Off',
                              onPause: _togglePause,
                              onSubtitles: () => _openPanel(_Tab.subtitles),
                              onAudio: () => _openPanel(_Tab.audio),
                              onSources: () => _openPanel(_Tab.sources),
                              onSettings: _openPanel,
                              onInfo: () => _openPanel(_Tab.info),
                              onEpisodes: _store == null ? null : _toggleEpisodes,
                              onNext: _store == null && widget.anime == null ? null : _playNext,
                              onPrevious: _store == null ? null : _playPrevious,
                            )
                          else
                            PlayerDock(
                                paused: !_playing,
                                seekSeconds: AppSettings.seekSeconds.value,
                                volume: _volume,
                                maxVolume: volumeTopOf(_player),
                                showVolume: playersHaveVolume,
                                subtitlesOn: _subtitle != 'Off',
                                fullscreen: _fullscreen,
                                onPause: _togglePause,
                                onBack: () => _seek(_position.value - Duration(seconds: AppSettings.seekSeconds.value)),
                                onForward: () => _seek(_position.value + Duration(seconds: AppSettings.seekSeconds.value)),
                                onVolume: (v) {
                                  setState(() => _volume = v);
                                  _player.setVolume(v);
                                },
                                onSubtitles: () => _openPanel(_Tab.subtitles),
                                onAudio: () => _openPanel(_Tab.audio),
                                onSpeed: () => _openPanel(_Tab.speed),
                                onSources: () => _openPanel(_Tab.sources),
                                onSettings: _openPanel,
                                onEpisodes: _store == null ? null : _toggleEpisodes,
                                onNext: _store == null && widget.anime == null ? null : _playNext,
                                onPrevious: _store == null ? null : _playPrevious,
                                onAspectRatio: () {
                                  _setShape(_shape.next, note: true);
                                  _poke();
                                },
                                shapeActive: _shape != PictureShape.fit,
                                landscape: size.width > size.height,
                                onRotate: _turnable && !widget.embedded && !widget.mini ? _turn : null,
                                onPip: _pipOk && !widget.embedded ? _enterPip : null,
                                onFullscreen: isDesktopNative ? _toggleFullscreen : null,
                              ),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: ExcludeFocus(
                    excluding: !_panel,
                    child: DpadRegion(
                      node: _panelRegion,
                      child: PlayerPanel(
                        open: _panel,
                        tab: _tab,
                        side: side,
                        top: top,
                        dockH: dockH,
                        onTab: (t) => setState(() => _tab = t),
                        body: _body,
                        bodyOf: _pane,
                        value: _value,
                      ),
                    ),
                  ),
                ),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 340),
                  curve: Curves.easeOutCubic,
                  top: 0,
                  bottom: 0,
                  width: syncW,
                  right: _sync || tvMenus ? 0 : -syncW,
                  child: IgnorePointer(
                    ignoring: !_sync,
                    child: AnimatedOpacity(
                      opacity: _sync ? 1 : 0,
                      duration: const Duration(milliseconds: 220),
                      child: ExcludeFocus(
                        excluding: !_sync,
                        child: DpadRegion(
                        node: _syncRegion,
                        child: SubtitleSyncPanel(
                        cues: _cues,
                        position: _position,
                        duration: _duration,
                        playing: _playing,
                        onPlayPause: _togglePause,
                        onSeekBy: (s) => _seek(_position.value + Duration(milliseconds: (s * 1000).round())),
                        offset: _subOffset,
                        onOffset: (v) {
                          _autoOffset = null;
                          _autoSyncStop();
                          setState(() => _subOffset = v);
                          _applySubDelay();
                        },
                        onClose: () => setState(() => _sync = false),
                      ),
                      ),
                      ),
                    ),
                  ),
                ),
                if (_store != null && _ep != null)
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 340),
                    curve: Curves.easeOutCubic,
                    top: 0,
                    bottom: 0,
                    width: episodesW,
                    right: _episodes || tvMenus ? 0 : -episodesW,
                    child: IgnorePointer(
                      ignoring: !_episodes,
                      child: AnimatedOpacity(
                        opacity: _episodes ? 1 : 0,
                        duration: const Duration(milliseconds: 220),
                        child: TickerMode(
                          enabled: _episodes,
                          child: ExcludeFocus(
                            excluding: !_episodes,
                            child: DpadRegion(
                              node: _episodesRegion,
                              child: EpisodesPanel(
                                store: _store,
                                current: _ep!,
                                onPick: _goTo,
                                onPrevious: _playPrevious,
                                onClose: () => setState(() => _episodes = false),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  right: side,
                  bottom: _chrome && !_locked ? dockH + 10 : 24 + bottomInset,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(position: Tween(begin: const Offset(.15, 0), end: Offset.zero).animate(a), child: child),
                    ),
                    child: _segNow == null || _upNext != null || _sync || _episodes || _locked || _panel
                        ? const SizedBox.shrink()
                        : _SkipButton(
                            key: ValueKey(_segNow),
                            segment: _segNow!,
                            position: _position,
                            duration: _duration,
                            compact: phone,
                            onTap: _skipSegment,
                          ),
                  ),
                ),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  right: side,
                  left: phone ? side : null,
                  width: phone ? null : 440,
                  bottom: _chrome ? dockH + 10 : 24 + bottomInset,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 320),
                    transitionBuilder: (child, a) => FadeTransition(
                      opacity: a,
                      child: SlideTransition(position: Tween(begin: const Offset(.12, 0), end: Offset.zero).animate(a), child: child),
                    ),
                    child: _upNext == null || _sync || _episodes || _locked
                        ? const SizedBox.shrink()
                        : UpNextCard(
                            key: ValueKey('${_upNext!.season}/${_upNext!.number}'),
                            episode: _upNext!,
                            auto: _upNextAtEnd,
                            compact: phone,
                            countdown: upNextWait,
                            onPlay: () {
                              final next = _upNext;
                              if (next != null) _goTo(next, next: true);
                            },
                            onDismiss: () => setState(() {
                              if (_upNextAtEnd) {
                                _endDismissed = true;
                              } else {
                                _upNextDismissed = true;
                              }
                              _upNext = null;
                              _upNextAtEnd = false;
                            }),
                          ),
                  ),
                ),
                if (_locked)
                  Positioned(
                    left: side,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: IgnorePointer(
                        ignoring: !_lockHint,
                        child: AnimatedOpacity(
                          opacity: _lockHint ? 1 : 0,
                          duration: const Duration(milliseconds: 200),
                          child: _UnlockButton(onTap: () => _setLocked(false)),
                        ),
                      ),
                    ),
                  ),
                if (_hud != null)
                  Align(
                    alignment: const Alignment(0, -.55),
                    child: IgnorePointer(child: _SwipeHud(brightness: _hud == 'brightness', value: _hudValue, maxVolume: volumeTopOf(_player))),
                  ),
                if (_sourcesOverlay)
                  Positioned.fill(
                    child: DpadRegion(
                      node: _sourcesRegion,
                      child: SourcesPage(
                        media: widget.media,
                        episode: _ep,
                        runtime: widget.runtime,
                        anime: widget.anime,
                        overlay: true,
                        playing: _pick?.stream,
                        onClose: () => setState(() => _sourcesOverlay = false),
                        onPick: _usePick,
                      ),
                    ),
                  ),
                if (isDesktopNative && !_fullscreen && !widget.embedded)
                  Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _picture.windowBar, child: const WindowBar())),
              ]),
            ),
          ),
         ),
        ),
      ),
    );
  }

  bool get _chromeUp => _chrome && !_sync && !_episodes && !_panelOverDock;

  Widget _fade(Widget child) => IgnorePointer(
    ignoring: !_chromeUp,
    child: ExcludeFocus(
      excluding: !_chromeUp,
      child: AnimatedOpacity(
        opacity: _chromeUp ? 1 : 0,
        duration: Duration(milliseconds: _chromeUp ? 110 : 280),
        child: RepaintBoundary(child: child),
      ),
    ),
  );

  Widget _filmSourcesPane(FilmSession session) {
    SourceState? shown(FilmState s) => switch (s) {
      FilmState.untried => null,
      FilmState.trying => SourceState.loading,
      FilmState.ready => SourceState.ready,
      FilmState.dead => SourceState.dead,
    };
    return FilmSourcesPane(
      allAtOnce: _allAtOnce,
      sources: [
        for (final s in session.sources)
          MenuFilmSource(
            id: s.source.id,
            name: s.source.name,
            note: s.source.note,
            servers: s.isMovy,
            state: s.isMovy ? SourceState.ready : shown(s.state),
            regions: s.isMovy || s.state == FilmState.ready
                ? regionsOf([for (final l in s.links) if (l.state != FilmState.dead) l.audio], original: _ownLanguage)
                : const [],
            links: [
              for (final l in s.links)
                MenuLink(
                  name: l.name,
                  quality: switch (l == _playingLink ? _nowQuality : l.quality) {
                    '' => null,
                    final q => q,
                  },
                  format: l.format,
                  audio: l.audio,
                  state: shown(l.state),
                  current: l == _playingLink,
                  unsupported: l.format == 'DASH' && !(_session?.dash ?? true),
                  onTap: () => _tapLink(l),
                ),
            ],
            onOpen: s.isMovy ? null : () => session.scrape(s),
          ),
      ],
    );
  }

  Widget _body(PanelFit fit) => _pane(_tab, fit);

  Widget _pane(_Tab tab, PanelFit fit) => switch (tab) {
    _Tab.sources when _films && _session != null => _filmSourcesPane(_session!),
    _Tab.sources => SourcesPane(
      now: _pick == null
          ? null
          : MenuNow(
              title: _value(_Tab.sources),
              leading: AddonLogo(addon: _pick!.stream.addon, size: 30),
              badges: _nowBadges.isEmpty ? null : BadgeRow(badges: _nowBadges, height: 14),
            ),
      onReportBad: _pick != null || (_films && _session != null) ? _reportBadCurrentSource : null,
      onMore: _pick == null || widget.embedded
          ? null
          : () => setState(() {
              _panel = false;
              _sourcesOverlay = true;
            }),
      sources: [
        for (final s in _servers)
          () {
            final i = _sources.indexWhere((x) => x.server == s.name);
            final current = i >= 0 && i == _source && !_loadingSources;
            return MenuSource(
              name: s.name,
              note: s.note,
              quality: i < 0 ? null : switch (current ? _nowQuality : _sources[i].quality) { '' => null, final q => q },
              state: _serverState[s.name] ?? _Srv.ready,
              current: current,
              onTap: () => current ? null : _pickNamed(s.name),
            );
          }(),
      ],
    ),
    _Tab.quality => QualityPane(
      auto: _variants.length > 1 && _hasAuto
          ? MenuQuality(
              label: 'Auto',
              detail: 'Highest this server has (${_variants.first.label})',
              selected: _variant == null,
              onTap: () => _pickQuality(null),
            )
          : null,
      only: _variants.length > 1
          ? null
          : MenuQuality(
              label: _nowQuality.isEmpty ? 'Loading…' : _nowQuality,
              detail: [
                if (_videoW > 0) '$_videoW×$_videoH',
                if (_sources.isNotEmpty) 'the only quality on ${_sources[_source].server}',
              ].join(' · '),
            ),
      items: [
        if (_variants.length > 1)
          for (var i = 0; i < _variants.length; i++)
            MenuQuality(
              label: _variants[i].label,
              detail: [
                if (_variants[i].width > 0) '${_variants[i].width}×${_variants[i].height}',
                if (_variants[i].bandwidth > 0 && _variants[i].width > 0) '${(_variants[i].bandwidth / 1e6).toStringAsFixed(1)} Mbps',
                if (_variants[i].decoderDoubt) "this TV's decoder may not play it",
              ].join(' · '),
              selected: _variant == i,
              onTap: () => _pickQuality(i),
            ),
      ],
    ),
    _Tab.audio => AudioPane(
      tracks: [
        for (final t in _audioTracks)
          MenuAudio(
            title: _audioName(t),
            detail: _audioInfo(t, single: _audioTracks.length == 1),
            current: t.id == _audioNow?.id,
            onTap: () {
              if (t.id == _audioNow?.id) return;
              _switch('Switching to ${_audioName(t)}', () {});
              _audioWanted = _audioName(t);
              _audioSetFor = _openSeq;
              _player.selectAudioTrack(t);
            },
          ),
      ],
      links: _linkLanguages,
      others: _otherSourceLanguages,
      linksCaption: 'ALSO ON ${(_playingLink?.source.name ?? '').toUpperCase()}',
      elsewhere: [
        for (final s in _servers)
          if (s.audio != null &&
              (_sources.isEmpty || _sources[_source].server != s.name) &&
              s.audio!.toLowerCase() != _playingLink?.audio?.toLowerCase() &&
              _servers.where((x) => x.audio == s.audio && _serverState[x.name] != _Srv.dead).firstOrNull == s)
            MenuAudio(title: s.audio!, detail: 'Dubbed · switches to ${s.name}', onTap: () => _pickNamed(s.name)),
        if (widget.anime != null && _sources.isNotEmpty && _sources[_source].audio != null)
          for (final s in _servers.where((s) => s.audio == null && _serverState[s.name] != _Srv.dead).take(1))
            MenuAudio(title: 'Japanese', detail: 'Original audio · switches to ${s.name}', onTap: () => _pickNamed(s.name)),
      ],
      sound: _tvPlayer ? const [] : [
        MenuStepper(
          title: 'Audio sync',
          detail: 'Fixes lip-sync · + plays the sound later',
          label: _delayLabel,
          changed: AppSettings.audioDelayMs.value != 0,
          onMinus: () => _nudgeDelay(-50),
          onPlus: () => _nudgeDelay(50),
          onReset: () => AppSettings.audioDelayMs.set(0),
        ),
        MenuChoice<String>(
          title: 'Channels',
          detail: 'Stereo folds surround down for headphones and TV speakers',
          value: _media3 && AppSettings.audioChannels.value == 'surround51' ? 'original' : AppSettings.audioChannels.value,
          options: [const ('original', 'Original'), if (!_media3) const ('surround51', '5.1'), const ('stereo', 'Stereo')],
          onChanged: AppSettings.audioChannels.set,
        ),
        MenuToggle(
          title: 'Volume levelling',
          detail: 'Evens out quiet talk and loud action',
          value: AppSettings.volumeLevelling.value,
          onChanged: AppSettings.volumeLevelling.set,
        ),
        if (!Platform.isIOS)
          MenuToggle(
            title: 'Passthrough',
            detail: 'Sends Dolby and DTS, Atmos too, untouched to a TV or receiver that takes them · not with levelling, stereo or other speeds',
            value: AppSettings.audioPassthrough.value,
            onChanged: AppSettings.audioPassthrough.set,
          ),
      ],
    ),
    _Tab.subtitles => SubtitlesPane(
      fit: fit,
      offset: _subOffset,
      tracks: [..._builtIn, ..._subtitleTracks],
      loading: _subsLoading,
      active: _activeSubTrack,
      art: widget.media.backdrop('w780'),
      onTrack: (t) {
        _subsChosen = true;
        _setSubtitleTrack(t);
      },
      onSync: _openSync,
      autoSync: AppSettings.autoSyncSubtitles.value,
      autoSyncNote: _autoSyncNote,
      onAutoSync: AppSettings.autoSyncSubtitles.set,
      onSyncNow: _canSyncNow ? _syncNow : null,
      onUndoSync: _syncMap != null ? _undoSync : null,
      onLoadLocal: _loadLocalSubtitle,
      secondaryActive: _secondarySubTrack,
      onSecondaryTrack: _notMpv ? _setSecondarySubtitleTrack : null,
    ),
    _Tab.speed => SpeedPane(
      speeds: [for (final s in _speeds) (s, _speedLabel(s))],
      more: [for (final s in _moreSpeeds) (s, _speedLabel(s))],
      value: _speed,
      position: _position,
      duration: _duration,
      onChanged: _setSpeed,
    ),
    _Tab.more => MorePane(
      sections: [
        ('PICTURE', [
          MenuChoice<PictureShape>(
            title: 'Aspect ratio',
            detail: 'Fill crops it to the screen, Stretch pulls it to it. 16:9, 4:3 and 21:9 last until the player closes',
            value: _shape,
            options: [for (final s in PictureShape.values) (s, s.label)],
            onChanged: _setShape,
          ),
          MenuStepper(
            title: 'Zoom',
            detail: 'Crop the black bars, or shrink the picture',
            label: '$_zoom%',
            changed: _zoom != 100,
            onMinus: () => _setZoom(_zoom - 5),
            onPlus: () => _setZoom(_zoom + 5),
            onReset: () => _setZoom(100),
          ),
          MenuStepper(
            title: 'Brightness',
            detail: 'Adjust picture luminance (50%–200%)',
            label: '$_pictureBrightness%',
            changed: _pictureBrightness != 100,
            onMinus: () => _stepBrightness(-10),
            onPlus: () => _stepBrightness(10),
            onReset: () => _stepBrightness(0),
          ),
          if (!_notMpv)
            MenuToggle(
              title: 'Ambient lighting',
              detail: 'Fills the black bars with a soft glow of the picture',
              value: AppSettings.ambientLight.value,
              onChanged: (on) {
                AppSettings.ambientLight.set(on);
                if (on && _shape != PictureShape.fit) _setShape(PictureShape.fit);
              },
            ),
        ]),
        ('CONTROLS', [
          MenuStepper(
            title: 'Audio sync',
            detail: 'Shift audio forward/back for Bluetooth speakers or headphones',
            label: _audioDelayMs == 0 ? '0 ms' : '${_audioDelayMs > 0 ? '+' : ''}$_audioDelayMs ms',
            changed: _audioDelayMs != 0,
            onMinus: () => _setAudioDelay(_audioDelayMs - 50),
            onPlus: () => _setAudioDelay(_audioDelayMs + 50),
            onReset: () => _setAudioDelay(0),
          ),
          if (!_notMpv)
            MenuRow(
              title: 'Take snapshot',
              detail: 'Save the current video frame as a PNG image',
              onTap: _takeSnapshot,
            ),
          MenuRow(
            title: _locked ? 'Unlock controls' : 'Lock screen controls',
            detail: 'Prevent accidental taps or key presses (L)',
            onTap: () {
              setState(() => _panel = false);
              _setLocked(!_locked);
            },
          ),
        ]),
        if (!_notMpv)
          ('UPSCALING', [
            for (final u in pz.Upscaler.offered)
              MenuRow(title: u.label, detail: u.detail, selected: pz.Upscaler.chosen(AppSettings.upscaler.value).id == u.id, start: false, onTap: () => AppSettings.upscaler.set(u.id)),
          ]),
        ('SLEEP TIMER', [
          MenuChoice<int>(
            title: _sleepTitle,
            value: _sleepMinutes ?? 0,
            options: const [(0, 'Off'), (15, '15m'), (30, '30m'), (60, '1h'), (90, '1½h'), (-1, 'Episode')],
            onChanged: _setSleep,
          ),
        ]),
        ('DISPLAY', [
          if ((Platform.isWindows || Platform.isLinux) && !_tvPlayer)
            MenuToggle(
              title: 'HDR',
              detail: 'Real HDR on an HDR screen · off maps it to SDR',
              value: AppSettings.hdrOutput.value,
              onChanged: AppSettings.hdrOutput.set,
            ),
          if (Platform.isWindows || Platform.isAndroid)
            MenuToggle(
              title: 'Match refresh rate',
              detail: Platform.isWindows ? "Switches the screen to the video's frame rate in full screen" : "Switches the screen to the video's frame rate",
              value: AppSettings.matchRefreshRate.value,
              onChanged: (on) {
                AppSettings.matchRefreshRate.set(on);
                setState(() {});
                if (on) {
                  _displayTried = false;
                  unawaited(_maybeMatchDisplay());
                } else {
                  unawaited(_display.restore());
                }
              },
            ),
        ]),
        ('OPEN', [
          if (_pipOk) MenuRow(title: 'Picture-in-picture', detail: 'Keep watching in a small window', chevron: true, onTap: _enterPip),
          if (_canDownload)
            MenuRow(
              title: 'Download',
              detail: 'Saves it to this device · see Downloads',
              onTap: _download,
            ),
          if (_canCopyLink)
            MenuRow(
              title: 'Copy link',
              detail: _linkIsLocal
                  ? 'Plays on this device only, while Vesper Movies stays open'
                  : (widget.server is IptvPlayback ? "The stream address · it holds your portal's sign-in" : 'The stream address, to paste into another app'),
              onTap: _copyLink,
            ),
          for (final p in _externals)
            MenuRow(title: 'Open in ${p.name}', detail: 'From where you are · Vesper Movies pauses', chevron: true, onTap: () => _openExternal(p)),
        ]),
        ('THIS VIDEO', [
          MenuRow(
            title: 'Stream info',
            detail: 'What is playing, and a card for reporting a problem',
            chevron: true,
            start: false,
            onTap: () => setState(() => _tab = _Tab.info),
          ),
        ]),
      ],
    ),
    _Tab.info => InfoPane(report: _report, onRefresh: () => unawaited(_refreshReport()), onBack: tvMenus ? null : () => setState(() => _tab = _Tab.more)),
  };
}


class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.media});
  final Media media;

  @override
  Widget build(BuildContext context) {
    final url = media.backdrop(Layout.isPhone(context) ? 'w1280' : 'original');
    return Stack(fit: StackFit.expand, children: [
      if (url != null)
        CachedNetworkImage(
          imageUrl: url,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.low,
          memCacheWidth: screenDecodeWidth(context),
          fadeInDuration: const Duration(milliseconds: 500),
          placeholder: (_, _) => media.backdrop() == null
              ? const ColoredBox(color: Colors.black)
              : Image(image: ResizeImage(CachedNetworkImageProvider(media.backdrop()!), width: screenDecodeWidth(context)), fit: BoxFit.cover),
          errorWidget: (_, _, _) => const ColoredBox(color: Colors.black),
        ),
      ColoredBox(color: Colors.black.withValues(alpha: .55)),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x99000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
            stops: [0, .2, .65, 1],
          ),
        ),
      ),
    ]);
  }
}

class _SkipBadge extends StatelessWidget {
  const _SkipBadge({required this.forward, required this.seconds});
  final bool forward;
  final int seconds;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(forward ? Icons.fast_forward_rounded : Icons.fast_rewind_rounded, size: 22, color: Colors.white);
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), borderRadius: BorderRadius.circular(28)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (!forward) ...[icon, const SizedBox(width: 6)],
          Text(
            '${forward ? '+' : '−'}${seconds}s',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white, fontFeatures: [FontFeature.tabularFigures()]),
          ),
          if (forward) ...[const SizedBox(width: 6), icon],
        ]),
      ),
    );
  }
}

class _FastBadge extends StatelessWidget {
  const _FastBadge();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), borderRadius: BorderRadius.circular(24)),
      child: const Row(mainAxisSize: MainAxisSize.min, children: [
        Text('2x', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white)),
        SizedBox(width: 4),
        Icon(Icons.fast_forward_rounded, size: 18, color: Colors.white),
      ]),
    ),
  );
}

class _Spinner extends StatelessWidget {
  const _Spinner({this.note});
  final String? note;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      SizedBox.square(
        dimension: 46,
        child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white, strokeCap: StrokeCap.round),
      ),
      AnimatedSize(
        duration: const Duration(milliseconds: 200),
        child: note == null
            ? const SizedBox(width: 0)
            : Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(note!, style: const TextStyle(fontSize: 13, color: VesperDark.textDim)),
              ),
      ),
    ]),
  );
}

class PlaybackProblem extends StatelessWidget {
  const PlaybackProblem({super.key, required this.title, required this.why, required this.hint});
  final String title;
  final String why;
  final String hint;

  static String _sentence(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: LayoutBuilder(
      builder: (context, box) {
        if (box.maxHeight < 260 || box.maxWidth < 300) {
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              why.isEmpty ? title : '$title: $why',
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, height: 1.3, fontWeight: FontWeight.w600, color: Colors.white),
            ),
          );
        }
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.error_outline_rounded, size: 34, color: Colors.white),
              const SizedBox(height: 12),
              Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: Colors.white)),
              for (final line in [why, hint])
                if (line.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_sentence(line), textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, height: 1.35, color: VesperDark.textDim)),
                  ),
            ]),
          ),
        );
      },
    ),
  );
}

class _PhoneTransport extends StatelessWidget {
  const _PhoneTransport({required this.paused, required this.buffering, required this.note, required this.onPause, required this.onSeek, required this.position});
  final bool paused;
  final bool buffering;
  final String? note;
  final VoidCallback onPause;
  final ValueChanged<Duration> onSeek;
  final ValueListenable<Duration> position;

  @override
  Widget build(BuildContext context) {
    final seek = AppSettings.seekSeconds.value;
    final (back, fwd) = switch (seek) {
      5 => (Icons.replay_5_rounded, Icons.forward_5_rounded),
      10 => (Icons.replay_10_rounded, Icons.forward_10_rounded),
      30 => (Icons.replay_30_rounded, Icons.forward_30_rounded),
      _ => (Icons.fast_rewind_rounded, Icons.fast_forward_rounded),
    };
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(mainAxisSize: MainAxisSize.min, children: [
        _IconBtn(icon: back, tooltip: 'Back ${seek}s', size: 30, onTap: () => onSeek(position.value - Duration(seconds: seek))),
        const SizedBox(width: 36),
        Pressable(
          onTap: onPause,
          autofocus: true,
          builder: (context, _, pressed) => AnimatedScale(
            scale: pressed ? .92 : 1,
            duration: const Duration(milliseconds: 120),
            child: SizedBox.square(
              dimension: 72,
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 160),
                  child: buffering && !paused
                      ? const SizedBox.square(
                          key: ValueKey('wait'),
                          dimension: 46,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white, strokeCap: StrokeCap.round),
                        )
                      : Container(
                          key: const ValueKey('button'),
                          width: 62,
                          height: 62,
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(26)),
                          child: Icon(paused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 36, color: Colors.black),
                        ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 36),
        _IconBtn(icon: fwd, tooltip: 'Forward ${seek}s', size: 30, onTap: () => onSeek(position.value + Duration(seconds: seek))),
      ]),
      if (note != null) ...[
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Text(note!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, color: VesperDark.textDim)),
        ),
      ],
    ]);
  }
}

class _IconBtn extends StatelessWidget {
  const _IconBtn({required this.icon, required this.tooltip, required this.onTap, this.size = 24});
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: tooltip,
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .88 : (hovered ? 1.12 : 1),
      duration: const Duration(milliseconds: 130),
      child: SizedBox.square(
        dimension: size + 20,
        child: Icon(icon, size: size, color: hovered ? Colors.white : const Color(0xFFE8E9F0)),
      ),
    ),
  );
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({super.key, required this.segment, required this.position, required this.duration, required this.compact, required this.onTap});
  final Segment segment;
  final ValueListenable<Duration> position;
  final ValueListenable<Duration> duration;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, pressed) => AnimatedScale(
      scale: pressed ? .95 : (hovered ? 1.03 : 1),
      duration: const Duration(milliseconds: 140),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(compact ? 22 : 26),
        child: Container(
          decoration: BoxDecoration(
            color: hovered ? const Color(0xF51D1D20) : const Color(0xE6101118),
            borderRadius: BorderRadius.circular(compact ? 22 : 26),
          ),
          child: Stack(children: [
            Padding(
              padding: EdgeInsets.fromLTRB(compact ? 16 : 20, compact ? 10 : 13, compact ? 14 : 18, compact ? 10 : 13),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(
                  segment.kind.action,
                  style: TextStyle(fontSize: compact ? 13.5 : 15, fontWeight: FontWeight.w800, letterSpacing: -.1),
                ),
                const SizedBox(width: 8),
                Icon(Icons.fast_forward_rounded, size: compact ? 18 : 20, color: VesperColors.accent),
              ]),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ValueListenableBuilder<Duration>(
                valueListenable: position,
                builder: (context, p, _) {
                  final end = segment.end ?? duration.value;
                  final span = (end - segment.start).inMilliseconds;
                  final f = span <= 0 ? 0.0 : ((p - segment.start).inMilliseconds / span).clamp(0.0, 1.0);
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: f,
                      child: Container(height: 2.5, color: VesperColors.accent.withValues(alpha: .85)),
                    ),
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    ),
  );
}

class _UnlockButton extends StatelessWidget {
  const _UnlockButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: 'Unlock',
    onTap: onTap,
    builder: (context, _, pressed) => AnimatedScale(
      scale: pressed ? .92 : 1,
      duration: const Duration(milliseconds: 120),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 18, 12),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .6), borderRadius: BorderRadius.circular(28)),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.lock_rounded, size: 22),
          SizedBox(width: 8),
          Text('Tap to unlock', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
        ]),
      ),
    ),
  );
}

class _SwipeHud extends StatelessWidget {
  const _SwipeHud({required this.brightness, required this.value, this.maxVolume = fullVolume});
  final bool brightness;

  final double value;
  final double maxVolume;

  @override
  Widget build(BuildContext context) {
    final percent = brightness ? value * 100 : value;
    final boosted = !brightness && volumeBoosted(percent);
    final icon = brightness
        ? (value < .35 ? Icons.brightness_low_rounded : (value < .7 ? Icons.brightness_medium_rounded : Icons.brightness_high_rounded))
        : (value == 0 ? Icons.volume_off_rounded : (value < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded));
    final boost = !brightness && maxVolume > fullVolume;
    return Container(
      width: 200,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: .62), borderRadius: BorderRadius.circular(30)),
      child: Row(children: [
        Icon(icon, size: 20, color: boosted ? VesperColors.accent : null),
        const SizedBox(width: 12),
        Expanded(
          child: LevelBar(
            value: brightness ? value : value / maxVolume,
            mark: boost ? fullVolume / maxVolume : null,
          ),
        ),
        const SizedBox(width: 12),
        Stack(alignment: Alignment.centerRight, children: [
          const Opacity(opacity: 0, child: Text('100%', softWrap: false, style: _number)),
          Text(
            '${percent.round()}%',
            softWrap: false,
            semanticsLabel: brightness ? 'Brightness ${percent.round()}%' : 'Volume ${percent.round()}%',
            style: boosted ? _number.copyWith(color: VesperColors.accent) : _number,
          ),
        ]),
      ]),
    );
  }

  static const _number = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]);
}

class _MiniPlayer extends StatefulWidget {
  const _MiniPlayer({required this.video, required this.playing, required this.onTogglePause, required this.onExpand});
  final Widget video;
  final bool playing;
  final VoidCallback onTogglePause;
  final Future<void> Function() onExpand;

  @override
  State<_MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<_MiniPlayer> {
  bool _hover = false;

  final _within = FocusNode(debugLabel: 'small player', canRequestFocus: false, skipTraversal: true);

  @override
  void dispose() {
    _within.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shown = _hover || (_within.hasFocus && InputModeTracker.isKeyboardMode(context));
    return Focus(
      focusNode: _within,
      onFocusChange: (_) => setState(() {}),
      child: _face(shown),
    );
  }

  Widget _face(bool shown) => MouseRegion(
    onEnter: (_) => setState(() => _hover = true),
    onExit: (_) => setState(() => _hover = false),
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.video,
        DragToMoveArea(
          child: GestureDetector(behavior: HitTestBehavior.translucent, onDoubleTap: widget.onExpand, child: const SizedBox.expand()),
        ),
        IgnorePointer(
          ignoring: !shown,
          child: AnimatedOpacity(
            opacity: shown ? 1 : 0,
            duration: const Duration(milliseconds: 160),
            child: Stack(
              children: [
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.center, colors: [Color(0x99000000), Color(0x00000000)]),
                    ),
                  ),
                ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: Row(
                    children: [
                      _MiniButton(icon: widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, tip: widget.playing ? 'Pause' : 'Play', onTap: widget.onTogglePause),
                      const SizedBox(width: 4),
                      _MiniButton(icon: Icons.open_in_full_rounded, tip: 'Back to the full window', onTap: () => widget.onExpand()),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class _MiniButton extends StatelessWidget {
  const _MiniButton({required this.icon, required this.tip, required this.onTap, this.size = 34, this.start = false});
  final IconData icon;
  final String tip;
  final VoidCallback onTap;
  final double size;

  final bool start;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tip,
    child: Pressable(
      onTap: onTap,
      autofocus: start,
      builder: (context, hovered, _) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: hovered ? .7 : .5)),
        child: Icon(icon, size: size * .56, color: Colors.white),
      ),
    ),
  );
}

class _MiniWindow extends StatefulWidget {
  const _MiniWindow({
    required this.video,
    required this.busy,
    required this.playing,
    required this.position,
    required this.duration,
    required this.onTogglePause,
    required this.onRestore,
    required this.onClose,
    this.cover,
    this.error,
    this.next,
  });
  final Widget video;
  final Widget? cover;
  final bool busy;
  final String? error;
  final bool playing;
  final ValueListenable<Duration> position;
  final ValueListenable<Duration> duration;
  final VoidCallback onTogglePause;
  final VoidCallback onRestore;
  final VoidCallback onClose;
  final Widget? next;

  @override
  State<_MiniWindow> createState() => _MiniWindowState();
}

class _MiniWindowState extends State<_MiniWindow> {
  bool _show = false;
  Timer? _hide;

  final _within = FocusNode(debugLabel: 'mini player', canRequestFocus: false, skipTraversal: true);
  bool get _held => _within.hasFocus && InputModeTracker.currentMode == InputMode.keyboard;

  void _onFocus(bool inside) {
    if (_held) {
      _hide?.cancel();
      if (!_show) setState(() => _show = true);
    } else if (!inside) {
      _conceal();
    }
  }

  void _reveal() {
    _hide?.cancel();
    if (!_show) setState(() => _show = true);
    _hide = Timer(const Duration(seconds: 3), _conceal);
  }

  void _conceal() {
    _hide?.cancel();
    if (_held) return;
    if (mounted && _show) setState(() => _show = false);
  }

  @override
  void dispose() {
    _hide?.cancel();
    _within.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _within,
    onFocusChange: _onFocus,
    child: _window(context),
  );

  Widget _window(BuildContext context) => MouseRegion(
    onEnter: (_) => _reveal(),
    onHover: (_) => _reveal(),
    onExit: (_) => _conceal(),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _show ? _conceal() : _reveal(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.video,
          ?widget.cover,
          if (widget.busy)
            const Center(
              child: SizedBox.square(dimension: 26, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white, strokeCap: StrokeCap.round)),
            )
          else if (widget.error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  widget.error!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11.5, color: VesperDark.textDim),
                ),
              ),
            ),
          IgnorePointer(
            ignoring: !_show,
            child: AnimatedOpacity(
              opacity: _show ? 1 : 0,
              duration: const Duration(milliseconds: 160),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Color(0x73000000)),
                  Positioned(top: 6, left: 6, child: _MiniButton(icon: Icons.open_in_full_rounded, tip: 'Back to full size', onTap: widget.onRestore)),
                  Positioned(top: 6, right: 6, child: _MiniButton(icon: Icons.close_rounded, tip: 'Close', onTap: widget.onClose)),
                  Center(
                    child: _MiniButton(
                      icon: widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      tip: widget.playing ? 'Pause' : 'Play',
                      size: 44,
                      start: true,
                      onTap: () {
                        widget.onTogglePause();
                        _reveal();
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (widget.next != null) Positioned(right: 6, bottom: 8, child: widget.next!),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              child: ValueListenableBuilder<Duration>(
                valueListenable: widget.position,
                builder: (context, p, _) {
                  final d = widget.duration.value.inMilliseconds;
                  return LinearProgressIndicator(
                    value: d <= 0 ? 0 : (p.inMilliseconds / d).clamp(0.0, 1.0),
                    minHeight: 2.5,
                    color: VesperColors.accent,
                    backgroundColor: const Color(0x33FFFFFF),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _MiniNext extends StatefulWidget {
  const _MiniNext({super.key, required this.label, required this.auto, required this.onPlay});
  final String label;
  final bool auto;
  final VoidCallback onPlay;

  @override
  State<_MiniNext> createState() => _MiniNextState();
}

class _MiniNextState extends State<_MiniNext> with SingleTickerProviderStateMixin {
  late final _timer = AnimationController(vsync: this, duration: upNextWait, animationBehavior: AnimationBehavior.preserve);

  @override
  void initState() {
    super.initState();
    _timer.addStatusListener((s) {
      if (s == AnimationStatus.completed) widget.onPlay();
    });
    if (widget.auto) _timer.forward();
  }

  @override
  void didUpdateWidget(_MiniNext old) {
    super.didUpdateWidget(old);
    if (widget.auto && !old.auto) _timer.forward(from: 0);
    if (!widget.auto && old.auto) _timer.reset();
  }

  @override
  void dispose() {
    _timer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Pressable(
    tooltip: 'Play the next episode',
    onTap: widget.onPlay,
    builder: (context, hovered, _) => Container(
      padding: const EdgeInsets.fromLTRB(6, 5, 10, 5),
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: hovered ? .88 : .72), borderRadius: BorderRadius.circular(22)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 20,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (widget.auto)
                  AnimatedBuilder(
                    animation: _timer,
                    builder: (context, _) => CircularProgressIndicator(value: _timer.value, strokeWidth: 2, color: VesperColors.accent, backgroundColor: const Color(0x33FFFFFF)),
                  ),
                const Icon(Icons.skip_next_rounded, size: 14, color: Colors.white),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Text(widget.label, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white)),
        ],
      ),
    ),
  );
}
