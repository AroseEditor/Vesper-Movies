import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/layout.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/theme.dart';
import '../../data/discord/discord_status.dart';
import '../../data/playback/audio_focus.dart';
import '../../data/playback/player_engine.dart';
import '../../data/live_tv/live_tv.dart';
import '../../data/live_tv/live_favorites.dart';
import '../../models/iptv/iptv_models.dart';
import '../../mpv/mpv.dart';
import '../../data/app_settings.dart';
import '../../dpad/dpad_picture.dart';
import '../../dpad/dpad_traversal.dart';
import '../../dpad/input_mode_tracker.dart';
import '../../widgets/audiobook_widgets.dart' show SeekBar;
import '../../widgets/common.dart';
import '../../widgets/section_chrome.dart';
import '../player/picture_shape.dart';
import '../player/picture_shape_button.dart';
import '../player/volume_slider.dart';
import '../shell/shell.dart' show WindowBar;

Future<void> openLivePlayer(BuildContext context, List<LiveItem> items, int index) {
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (_, _, _) => LiveTvPlayerPage(items: items, index: index),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));
}

class LiveTvPlayerPage extends StatefulWidget {
  const LiveTvPlayerPage({
    super.key,
    required this.items,
    required this.index,
    this.initialPosition,
    this.startPaused = false,
  });
  final List<LiveItem> items;
  final int index;
  final Duration? initialPosition;
  final bool startPaused;

  @override
  State<LiveTvPlayerPage> createState() => _LiveTvPlayerPageState();
}

class _LiveTvPlayerPageState extends State<LiveTvPlayerPage> with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused || defaultTargetPlatform != TargetPlatform.android) return;
    if (Pip.active.value || !_playing) return;
    unawaited(_player.pause());
  }

  late final _player = Player(useExoPlayer: PlayerEngine.forFullScreen);
  final _subs = <StreamSubscription<Object?>>[];
  final _position = ValueNotifier(Duration.zero);
  final _duration = ValueNotifier(Duration.zero);

  late int _index = widget.index;
  bool _playing = false;
  bool _buffering = true;
  bool _chrome = true;
  bool _list = false;
  bool _fullscreen = false;
  double _volume = 100;
  double _lastVolume = 100;
  String? _error;
  Future<List<EpgEntry>>? _epg;
  Timer? _hide;

  bool _userPaused = false;
  int _reconnects = 0;
  bool _reconnecting = false;
  Timer? _watchdog;
  Timer? _settled;
  DateTime _movedAt = DateTime.now();
  bool _movedSinceOpen = false;
  static const _tries = 6;

  LiveItem get _item => widget.items[_index];

  PictureShape _shape = rememberedPictureShape();
  final _videoBox = GlobalKey();

  Size? get _box => (_videoBox.currentContext?.findRenderObject() as RenderBox?)?.size;

  void _nextShape() {
    final s = nextPictureShape(_shape);
    keepPictureShape(s);
    setState(() => _shape = s);
    unawaited(applyPictureShape(_player, s, _box));
    _poke();
  }

  late final _picture = DpadPicture(
    debugLabel: 'live player',
    ownsKey: (key) => key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown || !_item.live,
    onChanged: () {
      if (mounted) setState(() {});
    },
    onKeyOnControls: () {
      if (mounted && _chrome) _poke();
    },
  );
  final _listRegion = DpadRegionNode(debugLabel: 'channels');

  void _enterControls() {
    _poke();
    _picture.toControls(shown: () => mounted && _chrome);
  }

  void _seekBy(int seconds) {
    final to = _position.value + Duration(seconds: seconds);
    _player.seek(to < Duration.zero ? Duration.zero : to);
    _poke();
  }

  void _backKey() {
    if (_list && DpadPicture.dpad) return setState(() => _list = false);
    if (_chrome && _picture.backToPicture(shown: _error == null && !_buffering && !_reconnecting)) {
      _hide?.cancel();
      setState(() {
        _chrome = false;
        _list = false;
      });
      return;
    }
    _back();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_turnable && AppSettings.playSideways.value) {
      _turned = true;
      unawaited(SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]));
    }
    _subs
      ..add(_player.streams.playing.listen((v) {
        setState(() => _playing = v);
        _discord();
      }))
      ..add(_player.streams.buffering.listen((v) => setState(() => _buffering = v)))
      ..add(_player.streams.completed.listen((done) {
        if (done && _item.live && !_userPaused) unawaited(_reconnect());
      }))
      ..add(_player.streams.position.listen((p) {
        if (p != _position.value) _moved();
        if ((p - _position.value).abs() >= const Duration(milliseconds: 200)) _position.value = p;
        if (!_item.live && DateTime.now().difference(_toldDiscord) > const Duration(seconds: 10)) _discord();
      }))
      ..add(_player.streams.duration.listen((d) => _duration.value = d))
      ..add(_player.streams.error.listen((e) {
        if (_item.live && !_userPaused && _reconnects < _tries) {
          unawaited(_reconnect());
          return;
        }
        setState(() => _error = e.message);
      }));
    _watchdog = Timer.periodic(const Duration(seconds: 2), (_) => _checkLive());
    LiveFavorites.load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _open(initialSeek: widget.initialPosition, play: !widget.startPaused);
    });
    _picture.attach();
    _poke();
  }


  bool _turned = false;

  bool get _turnable => (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) && !PlatformDetector.isTV();

  void _turn() {
    final size = MediaQuery.sizeOf(context);
    _turned = true;
    unawaited(SystemChrome.setPreferredOrientations(
      size.width > size.height ? const [DeviceOrientation.portraitUp] : const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    ));
    _poke();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hide?.cancel();
    _watchdog?.cancel();
    _settled?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    if (_turned) unawaited(SystemChrome.setPreferredOrientations(const []));
    if (_fullscreen && isDesktopNative) windowManager.setFullScreen(false);
    AudioFocus.release(this);
    DiscordStatus.channel.hide(this);
    _picture.dispose();
    _listRegion.dispose();
    _player.dispose();
    _position.dispose();
    _duration.dispose();
    super.dispose();
  }

  DateTime _tunedAt = DateTime.now();
  DateTime _toldDiscord = DateTime.fromMillisecondsSinceEpoch(0);

  void _discord() {
    if (!DiscordStatus.here || !mounted) return;
    _toldDiscord = DateTime.now();
    final it = _item;
    DiscordStatus.channel.show(
      this,
      NowChannel(
        name: it.title,
        logo: discordImage(it.logo),
        live: it.live,
        paused: !_playing && !_buffering,
        since: _tunedAt,
        position: _position.value,
        duration: _duration.value,
        at: _toldDiscord,
      ),
    );
  }

  Future<void> _open({Duration? initialSeek, bool play = true}) async {
    AudioFocus.claim(this, _pausedElsewhere);
    _userPaused = !play;
    _movedAt = DateTime.now();
    _movedSinceOpen = false;
    setState(() {
      _error = null;
      _buffering = true;
      _epg = _item.epg?.call();
    });
    _tunedAt = DateTime.now();
    _discord();
    try {
      final asMpv = _player.playerType == 'exoplayer' || _player.playerType == 'webos' || _player.playerType == 'tizen';
      final start = !_item.live && initialSeek != null && initialSeek > Duration.zero ? initialSeek : null;
      await _player.open(
        Media(_item.url, headers: asMpv ? const {'User-Agent': 'libmpv'} : null, start: start),
        play: play,
      );
      if (mounted) unawaited(applyPictureShape(_player, _shape, _box));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _zap(int dir) {
    if (widget.items.length < 2) return;
    _index = (_index + dir) % widget.items.length;
    _reconnects = 0;
    _reconnecting = false;
    _open();
    _poke();
  }

  void _toggle() {
    if (!_playing) AudioFocus.claim(this, _pausedElsewhere);
    _userPaused = _playing;
    if (!_userPaused) _movedAt = DateTime.now();
    _player.playOrPause();
    _poke();
  }

  void _pausedElsewhere() {
    _userPaused = true;
    _player.pause();
  }

  void _moved() {
    _movedAt = DateTime.now();
    _movedSinceOpen = true;
    if (_reconnects > 0 && !(_settled?.isActive ?? false)) {
      _settled = Timer(const Duration(seconds: 20), () {
        _reconnects = 0;
        if (mounted) setState(() {});
      });
    }
    if (_reconnecting || _error != null) {
      setState(() {
        _reconnecting = false;
        _error = null;
      });
    }
  }

  void _checkLive() {
    if (!mounted || !_item.live || _userPaused || _reconnecting || _error != null) return;
    final allowed = _movedSinceOpen ? const Duration(seconds: 12) : const Duration(seconds: 25);
    if (DateTime.now().difference(_movedAt) > allowed) unawaited(_reconnect());
  }

  Future<void> _reconnect() async {
    if (!mounted || _reconnecting) return;
    _settled?.cancel();
    if (_reconnects >= _tries) {
      setState(() => _error ??= "The channel stopped and didn't come back");
      return;
    }
    _reconnects++;
    setState(() => _reconnecting = true);
    final index = _index;
    await Future<void>.delayed(Duration(seconds: math.min(2 << (_reconnects - 1), 20)));
    if (!mounted || index != _index || !_reconnecting) return;
    await _open();
    if (mounted) setState(() => _reconnecting = false);
    _movedAt = DateTime.now();
  }

  void _setVolume(double v) {
    setState(() => _volume = v.clamp(0.0, volumeTopOf(_player)));
    _player.setVolume(_volume);
  }

  void _mute() {
    if (_volume > 0) {
      _lastVolume = _volume;
      _setVolume(0);
    } else {
      _setVolume(_lastVolume == 0 ? 100 : _lastVolume);
    }
  }

  Future<void> _toggleFullscreen() async {
    if (!isDesktopNative) return;
    _fullscreen = !_fullscreen;
    await windowManager.setFullScreen(_fullscreen);
    setState(() {});
  }

  void _back() {
    if (_fullscreen) {
      _toggleFullscreen();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  DateTime? _lastTap;
  bool _isDoubleTap() {
    final now = DateTime.now();
    final hit = _lastTap != null && now.difference(_lastTap!) < const Duration(milliseconds: 300);
    _lastTap = hit ? null : now;
    return hit;
  }

  void _poke() {
    _hide?.cancel();
    if (!_chrome) setState(() => _chrome = true);
    _hide = Timer(Duration(seconds: _list ? 8 : 4), () {
      if (mounted && _playing) {
        setState(() {
          _chrome = false;
          _list = false;
        });
        _picture.toPicture();
      }
    });
  }

  void _toggleList() {
    setState(() => _list = !_list);
    _poke();
  }

  @override
  Widget build(BuildContext context) {
    final phone = PlatformDetector.isMobile(context) && Layout.isPhone(context);
    final top = _fullscreen ? 0.0 : Layout.windowChrome(context);
    final seek = AppSettings.seekSeconds.value;
    _picture.menuIs(_list ? _listRegion : null, returned: _poke);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.goBack, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.browserBack, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.gameButtonB, includeRepeats: false): _backKey,
        const SingleActivator(LogicalKeyboardKey.space): _toggle,
        const SingleActivator(LogicalKeyboardKey.keyF): _toggleFullscreen,
        const SingleActivator(LogicalKeyboardKey.keyM): _mute,
        const SingleActivator(LogicalKeyboardKey.keyC): _toggleList,
        const SingleActivator(LogicalKeyboardKey.channelUp, includeRepeats: false): () => _zap(1),
        const SingleActivator(LogicalKeyboardKey.channelDown, includeRepeats: false): () => _zap(-1),
        const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious, includeRepeats: false): () => _zap(-1),
        const SingleActivator(LogicalKeyboardKey.mediaTrackNext, includeRepeats: false): () => _zap(1),
        const SingleActivator(LogicalKeyboardKey.mediaPlayPause, includeRepeats: false): _toggle,
        const SingleActivator(LogicalKeyboardKey.mediaPlay, includeRepeats: false): () {
          if (!_playing) _toggle();
        },
        const SingleActivator(LogicalKeyboardKey.mediaPause, includeRepeats: false): () {
          if (_playing) _toggle();
        },
        if (_picture.onPicture) ...{
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _zap(-1),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _zap(1),
          if (_item.live) ...{
            const SingleActivator(LogicalKeyboardKey.arrowLeft, includeRepeats: false): _enterControls,
            const SingleActivator(LogicalKeyboardKey.arrowRight, includeRepeats: false): _enterControls,
          } else ...{
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _seekBy(-seek),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () => _seekBy(seek),
          },
          const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.select, includeRepeats: false): _enterControls,
          const SingleActivator(LogicalKeyboardKey.gameButtonA, includeRepeats: false): _enterControls,
        },
      },
      child: Focus(
        focusNode: _picture.node,
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: MouseRegion(
            cursor: _chrome ? MouseCursor.defer : SystemMouseCursors.none,
            onHover: (_) => _poke(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (_isDoubleTap()) {
                  _toggleFullscreen();
                } else if (_chrome) {
                  setState(() {
                    _chrome = false;
                    _list = false;
                  });
                } else {
                  _poke();
                }
              },
              child: Stack(children: [
                Positioned.fill(child: KeyedSubtree(key: _videoBox, child: VesperVideo(player: _player))),
                if ((_buffering || _reconnecting) && _error == null)
                  Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      SizedBox.square(dimension: 36, child: CircularProgressIndicator(strokeWidth: 2.6, color: VesperColors.accent)),
                      if (_reconnecting) ...[
                        const SizedBox(height: 14),
                        Text(
                          _reconnects > 1 ? 'Reconnecting… (try $_reconnects of $_tries)' : 'Reconnecting…',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white, shadows: [Shadow(blurRadius: 8)]),
                        ),
                      ],
                    ]),
                  ),
                if (_error != null) Center(child: _errorCard()),
                _fade(
                  Align(
                    alignment: Alignment.topCenter,
                    child: Container(
                      padding: EdgeInsets.fromLTRB(phone ? 12 : 24, top + 12, phone ? 12 : 24, 40),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xCC000000), Color(0x00000000)],
                        ),
                      ),
                      child: DpadRail(onEdge: _picture.toWindowBar, child: Row(children: [
                        GlassIconButton(icon: Icons.arrow_back_rounded, label: 'Back (Esc)', size: 40, onTap: _back),
                        const SizedBox(width: 14),
                        if (_item.logo != null && _item.logo!.isNotEmpty) ...[
                          SizedBox(width: 44, height: 32, child: NetImage(url: _item.logo, fit: BoxFit.contain, fallback: Icons.live_tv_rounded, decodeWidth: NetImage.decodeWidthFor(context, 44))),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                            Text(_item.title,
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                            if (_item.subtitle != null)
                              Text(_item.subtitle!,
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: VesperDark.textDim)),
                          ]),
                        ),
                        if (_item.live) const _LiveBadge(),
                        if (_item.favoriteKey case final key?) ...[
                          const SizedBox(width: 10),
                          ValueListenableBuilder<Set<String>>(
                            valueListenable: LiveFavorites.ids,
                            builder: (context, ids, _) {
                              final on = ids.contains(key);
                              return GlassIconButton(
                                icon: on ? Icons.star_rounded : Icons.star_border_rounded,
                                label: on ? 'Remove from favorites' : 'Add to favorites',
                                size: 40,
                                onTap: () => LiveFavorites.toggleChannel(FavoriteChannel(key: key, title: _item.title, url: _item.url, logo: _item.logo, from: _item.subtitle)),
                              );
                            },
                          ),
                        ],
                        if (_turnable) ...[
                          const SizedBox(width: 10),
                          Builder(builder: (context) {
                            final sideways = MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height;
                            return GlassIconButton(
                              icon: sideways ? Icons.stay_current_portrait_rounded : Icons.screen_rotation_rounded,
                              label: sideways ? 'Turn upright' : 'Turn sideways',
                              size: 40,
                              onTap: _turn,
                            );
                          }),
                        ],
                        if (widget.items.length > 1) ...[
                          const SizedBox(width: 10),
                          GlassIconButton(
                            icon: Icons.list_rounded,
                            label: 'Channels (C)',
                            size: 40,
                            onTap: _toggleList,
                          ),
                        ],
                      ])),
                    ),
                  ),
                ),
                _fade(
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      padding: EdgeInsets.fromLTRB(phone ? 12 : 24, 50, phone ? 12 : 24, 18 + MediaQuery.paddingOf(context).bottom),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Color(0xE6000000), Color(0x00000000)],
                        ),
                      ),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        if (_item.live && _epg != null) _EpgStrip(future: _epg!),
                        if (!_item.live) SeekBar(position: _position, duration: _duration, onSeek: _player.seek),
                        const SizedBox(height: 6),
                        Row(children: [
                          if (widget.items.length > 1)
                            IconButton(tooltip: 'Previous channel (↑)', onPressed: () => _zap(-1), icon: const Icon(Icons.skip_previous_rounded)),
                          DpadStart(
                            child: IconButton(
                              tooltip: _playing ? 'Pause' : 'Play',
                              iconSize: 34,
                              onPressed: _toggle,
                              icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                            ),
                          ),
                          if (widget.items.length > 1)
                            IconButton(tooltip: 'Next channel (↓)', onPressed: () => _zap(1), icon: const Icon(Icons.skip_next_rounded)),
                          const SizedBox(width: 8),
                          if (playersHaveVolume)
                          IconButton(
                            tooltip: 'Mute (M)',
                            onPressed: _mute,
                            icon: Icon(
                              _volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                              color: volumeBoosted(_volume) ? VesperColors.accent : null,
                            ),
                          ),
                          if (!phone && playersHaveVolume)
                            SizedBox(
                              width: 120,
                              child: SliderTheme(
                                data: SliderThemeData(
                                  trackHeight: 3,
                                  activeTrackColor: Colors.white,
                                  inactiveTrackColor: Colors.white.withValues(alpha: .2),
                                  thumbColor: Colors.white,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
                                ),
                                child: ExcludeFocus(
                                  excluding: InputModeTracker.isKeyboardMode(context),
                                  child: VolumeSlider(volume: _volume, max: volumeTopOf(_player), onChanged: _setVolume),
                                ),
                              ),
                            ),
                          const Spacer(),
                          PictureShapeButton(shape: _shape, onTap: _nextShape),
                          const SizedBox(width: 8),
                          if (isDesktopNative)
                            IconButton(
                              tooltip: 'Full screen (F)',
                              onPressed: _toggleFullscreen,
                              icon: Icon(_fullscreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded),
                            ),
                        ]),
                      ]),
                    ),
                  ),
                ),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                  top: top + 70,
                  bottom: 110,
                  right: _list ? 16 : -360,
                  width: phone ? 280 : 340,
                  child: Listener(
                    onPointerSignal: (_) => _poke(),
                    onPointerDown: (_) => _poke(),
                    child: Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onKeyEvent: (_, _) {
                        if (_list) _poke();
                        return KeyEventResult.ignored;
                      },
                      child: ExcludeFocus(excluding: !_list, child: DpadRegion(node: _listRegion, child: _channelList())),
                    ),
                  ),
                ),
                if (isDesktopNative && !_fullscreen)
                  Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _picture.windowBar, child: const WindowBar())),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fade(Widget child) => IgnorePointer(
        ignoring: !_chrome,
        child: ExcludeFocus(
          excluding: !_chrome,
          child: AnimatedOpacity(opacity: _chrome ? 1 : 0, duration: Duration(milliseconds: _chrome ? 110 : 280), child: RepaintBoundary(child: child)),
        ),
      );

  Widget _errorCard() => Glass(
        radius: 18,
        opacity: .8,
        padding: const EdgeInsets.all(22),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.signal_wifi_connected_no_internet_4_rounded, size: 32, color: VesperColors.alert),
          const SizedBox(height: 10),
          const Text("This stream isn't playing", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Text('The source may be offline or busy.', style: TextStyle(fontSize: 12.5, color: VesperDark.textDim)),
          const SizedBox(height: 14),
          Row(mainAxisSize: MainAxisSize.min, children: [
            TextButton(onPressed: _open, child: const Text('Retry')),
            if (widget.items.length > 1) TextButton(onPressed: () => _zap(1), child: const Text('Next channel')),
          ]),
        ]),
      );

  Widget _channelList() => Glass(
        radius: 18,
        opacity: .82,
        child: ListView.builder(
          padding: const EdgeInsets.all(8),
          itemCount: widget.items.length,
          itemBuilder: (context, i) {
            final it = widget.items[i];
            final current = i == _index;
            return Pressable(
              autofocus: current,
              onTap: () {
                _index = i;
                _open();
              },
              builder: (context, hovered, _) => Container(
                height: 52,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: current ? VesperColors.accent.withValues(alpha: .16) : Colors.white.withValues(alpha: hovered ? .07 : 0),
                ),
                child: Row(children: [
                  SizedBox(width: 40, height: 28, child: NetImage(url: it.logo, fit: BoxFit.contain, fallback: Icons.live_tv_rounded, decodeWidth: NetImage.decodeWidthFor(context, 40))),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(it.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                          color: current ? VesperColors.accent : VesperDark.text,
                        )),
                  ),
                ]),
              ),
            );
          },
        ),
      );
}

class _LiveBadge extends StatelessWidget {
  const _LiveBadge();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: const Color(0xFFE5383B), borderRadius: BorderRadius.circular(5)),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.circle, size: 7, color: Colors.white),
          SizedBox(width: 5),
          Text('LIVE', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, letterSpacing: .6, color: Colors.white)),
        ]),
      );
}

class _EpgStrip extends StatelessWidget {
  const _EpgStrip({required this.future});
  final Future<List<EpgEntry>> future;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<EpgEntry>>(
        future: future,
        builder: (context, snap) {
          final now = DateTime.now();
          final list = snap.data ?? const <EpgEntry>[];
          final i = list.indexWhere((e) => !e.start.isAfter(now) && e.stop.isAfter(now));
          if (i < 0) return const SizedBox.shrink();
          final cur = list[i];
          final next = i + 1 < list.length ? list[i + 1] : null;
          final span = cur.stop.difference(cur.start).inSeconds;
          final f = span <= 0 ? 0.0 : (now.difference(cur.start).inSeconds / span).clamp(0.0, 1.0);
          String hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('NOW  ', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900, color: VesperColors.accent, letterSpacing: .6)),
                Expanded(
                  child: Text(cur.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                ),
                Text('${hm(cur.start)} – ${hm(cur.stop)}', style: const TextStyle(fontSize: 12, color: VesperDark.textDim)),
              ]),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: f,
                  minHeight: 3,
                  backgroundColor: Colors.white.withValues(alpha: .15),
                  color: VesperColors.accent,
                ),
              ),
              if (next != null) ...[
                const SizedBox(height: 6),
                Text('Next  ${hm(next.start)}  ${next.title}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: VesperDark.textDim)),
              ],
            ]),
          );
        },
      );
}
