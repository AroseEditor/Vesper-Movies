import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import '../../core/accent.dart';
import 'package:flutter/services.dart';

import '../../core/compat.dart' show reorderTo;
import '../../core/layout.dart';
import '../../core/platform/platform_detector.dart';
import '../../core/theme.dart';
import '../../core/lean.dart';
import '../../data/music/music_player.dart';
import '../../models/music/music_track.dart';
import '../../dpad/dpad_picture.dart';
import '../../dpad/dpad_seek.dart';
import '../../dpad/dpad_traversal.dart';
import '../../dpad/focus_navigation_intent.dart' show DirectionalShortcutFocusNode;
import '../../widgets/common.dart';
import '../../widgets/follow_hold.dart';
import '../../widgets/music_widgets.dart';
import '../../widgets/section_chrome.dart';
import 'music_detail_pages.dart';
import '../shell/shell.dart' show WindowBar;
import 'music_ui.dart' show LikeButton, showAddToPlaylist;

class MusicPlayerPage extends StatefulWidget {
  const MusicPlayerPage({super.key});

  static bool get isOpen => _MusicPlayerPageState._open > 0;

  @override
  State<MusicPlayerPage> createState() => _MusicPlayerPageState();
}

final _volumeKeys = <LogicalKeyboardKey>{LogicalKeyboardKey.audioVolumeUp, LogicalKeyboardKey.audioVolumeDown, LogicalKeyboardKey.audioVolumeMute};

class _MusicPlayerPageState extends State<MusicPlayerPage> {
  static int _open = 0;
  final _p = MusicPlayer.instance;

  bool _dark = false;
  late final _darkNode = DirectionalShortcutFocusNode(debugLabel: 'screen off', skipTraversal: true, consumesDirectionalKeys: (_) => false);
  FocusNode? _beforeDark;
  LogicalKeyboardKey? _waking;
  Timer? _darkTick;
  final _random = math.Random();
  Alignment _lineAt = const Alignment(0, .3);

  int _view = 0;
  int _panel = 1;

  late final _picture = DpadPicture(
    debugLabel: 'music player',
    controlsAlwaysShown: true,
    ownsKey: (key) => key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight,
    onChanged: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void initState() {
    super.initState();
    _open++;
    _picture.attach();
    FocusManager.instance.addEarlyKeyEventHandler(_darkKeys);
  }

  @override
  void dispose() {
    _open--;
    FocusManager.instance.removeEarlyKeyEventHandler(_darkKeys);
    _darkTick?.cancel();
    _darkNode.dispose();
    _picture.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).maybePop();

  void _screenOff() {
    if (_dark) return;
    _beforeDark = FocusManager.instance.primaryFocus;
    _waking = null;
    setState(() => _dark = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _dark) _darkNode.requestFocus();
    });
    _darkTick = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() => _lineAt = Alignment(_random.nextDouble() * 1.6 - .8, _random.nextDouble() * 1.6 - .8));
    });
  }

  void _wake() {
    if (!_dark) return;
    _darkTick?.cancel();
    _darkTick = null;
    final back = _beforeDark;
    _beforeDark = null;
    if (back != null && Dpad.isStop(back)) {
      back.requestFocus();
    } else {
      _picture.node.requestFocus();
    }
    setState(() => _dark = false);
  }

  KeyEventResult _darkKeys(KeyEvent event) {
    final key = event.logicalKey;
    if (!_dark && _waking == null) return KeyEventResult.ignored;
    if (_volumeKeys.contains(key)) return KeyEventResult.ignored;
    if (_dark) {
      if (event is KeyDownEvent) {
        _waking = key;
        _wake();
      }
      return KeyEventResult.handled;
    }
    if (key != _waking) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      _waking = null;
      return KeyEventResult.ignored;
    }
    if (event is KeyUpEvent) _waking = null;
    return KeyEventResult.handled;
  }

  void _seekBy(int seconds) {
    final d = _p.position.value + Duration(seconds: seconds);
    _p.seek(d < Duration.zero ? Duration.zero : d);
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final top = Layout.windowChrome(context);
    _picture.watchMode(context);
    return PopScope(
      canPop: !_dark,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _wake();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false): _close,
          const SingleActivator(LogicalKeyboardKey.goBack, includeRepeats: false): _close,
          const SingleActivator(LogicalKeyboardKey.browserBack, includeRepeats: false): _close,
          const SingleActivator(LogicalKeyboardKey.gameButtonB, includeRepeats: false): _close,
          const SingleActivator(LogicalKeyboardKey.space): _p.toggle,
          const SingleActivator(LogicalKeyboardKey.mediaPlayPause, includeRepeats: false): _p.toggle,
          const SingleActivator(LogicalKeyboardKey.mediaTrackNext, includeRepeats: false): _p.next,
          const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious, includeRepeats: false): _p.previous,
          const SingleActivator(LogicalKeyboardKey.mediaFastForward): () => _seekBy(5),
          const SingleActivator(LogicalKeyboardKey.mediaRewind): () => _seekBy(-5),
          if (_picture.onPicture) ...{
            const SingleActivator(LogicalKeyboardKey.arrowRight): () => _seekBy(5),
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () => _seekBy(-5),
            const SingleActivator(LogicalKeyboardKey.arrowUp, includeRepeats: false): _picture.toControls,
            const SingleActivator(LogicalKeyboardKey.arrowDown, includeRepeats: false): _picture.toControls,
            const SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false): _picture.toControls,
            const SingleActivator(LogicalKeyboardKey.select, includeRepeats: false): _picture.toControls,
            const SingleActivator(LogicalKeyboardKey.gameButtonA, includeRepeats: false): _picture.toControls,
          },
        },
        child: Focus(
          focusNode: _picture.node,
          autofocus: true,
          child: Stack(fit: StackFit.expand, children: [
            Offstage(offstage: _dark, child: _page(phone, top)),
            if (_dark) _ScreenOff(node: _darkNode, lineAt: _lineAt, onWake: _wake),
          ]),
        ),
      ),
    );
  }

  Widget _page(bool phone, double top) => Scaffold(
        backgroundColor: VesperDark.bg,
        body: ListenableBuilder(
          listenable: _p,
          builder: (context, _) {
            final t = _p.current;
            if (t == null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _close();
              });
              return const SizedBox.shrink();
            }
            return Stack(children: [
              Positioned.fill(child: _Backdrop(url: t.coverUrl)),
              SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(phone ? 20 : 40, top + (phone ? 8 : 16), phone ? 20 : 40, phone ? 16 : 28),
                  child: Column(children: [
                    _topBar(t),
                    SizedBox(height: phone ? 12 : 24),
                    Expanded(child: phone ? _phoneBody(t) : _wideBody(t)),
                  ]),
                ),
              ),
              if (isDesktopNative) Positioned(top: 0, left: 0, right: 0, child: DpadRegion(node: _picture.windowBar, child: const WindowBar())),
            ]);
          },
        ),
      );

  Widget _topBar(MusicTrack t) => DpadRail(onEdge: _picture.toWindowBar, child: Row(children: [
        GlassIconButton(icon: Icons.keyboard_arrow_down_rounded, label: 'Close (Esc)', size: 40, onTap: _close),
        const Spacer(),
        Column(children: [
          const Text('NOW PLAYING', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: VesperDark.textDim)),
          const SizedBox(height: 2),
          Text(t.album, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
        ]),
        const Spacer(),
        if (PlatformDetector.isTV()) ...[
          PillButton(icon: Icons.bedtime_rounded, label: 'Screen off', onTap: _screenOff),
          const SizedBox(width: 8),
        ],
        GlassIconButton(
          icon: Icons.more_horiz_rounded,
          label: 'More',
          size: 40,
          onTap: () {
            final size = MediaQuery.sizeOf(context);
            showTrackMenu(context, t, Offset(size.width - 60, 80));
          },
        ),
      ]));

  Widget _phoneBody(MusicTrack t) => Column(children: [
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 280),
            child: switch (_view) {
              1 => _LyricsView(key: ValueKey('lyrics/${t.id}'), track: t),
              2 => const _QueueView(key: ValueKey('queue')),
              _ => Center(key: const ValueKey('art'), child: _Cover(track: t)),
            },
          ),
        ),
        const SizedBox(height: 18),
        _Info(track: t),
        const SizedBox(height: 14),
        _Seek(player: _p),
        const SizedBox(height: 8),
        _Transport(player: _p),
        const SizedBox(height: 12),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          FilterChipPill(label: 'Lyrics', icon: Icons.lyrics_outlined, selected: _view == 1, onTap: () => setState(() => _view = _view == 1 ? 0 : 1)),
          const SizedBox(width: 8),
          FilterChipPill(label: 'Up next', icon: Icons.queue_music_rounded, selected: _view == 2, onTap: () => setState(() => _view = _view == 2 ? 0 : 2)),
        ]),
      ]);

  Widget _wideBody(MusicTrack t) => Row(children: [
        Expanded(
          flex: 5,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: _Cover(track: t)),
                const SizedBox(height: 28),
                _Info(track: t),
                const SizedBox(height: 18),
                _Seek(player: _p),
                const SizedBox(height: 10),
                _Transport(player: _p),
                if (playersHaveVolume) ...[
                  const SizedBox(height: 14),
                  _Volume(player: _p),
                ],
              ]),
            ),
          ),
        ),
        const SizedBox(width: 40),
        Expanded(
          flex: 4,
          child: Glass(
            radius: 22,
            opacity: .35,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(children: [
                  FilterChipPill(label: 'Lyrics', icon: Icons.lyrics_outlined, selected: _panel == 1, onTap: () => setState(() => _panel = 1)),
                  const SizedBox(width: 8),
                  FilterChipPill(label: 'Up next', icon: Icons.queue_music_rounded, selected: _panel == 2, onTap: () => setState(() => _panel = 2)),
                ]),
              ),
              Expanded(
                child: DpadRail(
                  axis: Axis.vertical,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 280),
                    child: _panel == 1 ? _LyricsView(key: ValueKey('lyrics/${t.id}'), track: t) : const _QueueView(key: ValueKey('queue')),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ]);
}

class _ScreenOff extends StatelessWidget {
  const _ScreenOff({required this.node, required this.lineAt, required this.onWake});
  final FocusNode node;
  final Alignment lineAt;
  final VoidCallback onWake;

  @override
  Widget build(BuildContext context) {
    final p = MusicPlayer.instance;
    final dim = Colors.white.withValues(alpha: .22);
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (_) => onWake(),
      child: Focus(
        focusNode: node,
        onKeyEvent: (_, event) => _volumeKeys.contains(event.logicalKey) ? KeyEventResult.ignored : KeyEventResult.handled,
        child: Material(
          type: MaterialType.transparency,
          child: ColoredBox(
            color: Colors.black,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(40),
                child: Align(
                  alignment: lineAt,
                  child: ListenableBuilder(
                    listenable: p,
                    builder: (context, _) {
                      final t = p.current;
                      final time = MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.now(), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
                      return Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(time, style: TextStyle(fontSize: 34, fontWeight: FontWeight.w300, color: dim, fontFeatures: const [FontFeature.tabularFigures()])),
                        if (t != null) ...[
                          const SizedBox(height: 4),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 420),
                            child: Text('${t.title}  ·  ${t.artist}',
                                maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: dim)),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Text('Press any key', style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: .14))),
                      ]);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 800),
        child: Stack(key: ValueKey(url), fit: StackFit.expand, children: [
          if (Lean.on)
            ArtWash(url: url, sigma: 70, filter: ArtWash.veil(VesperDark.bg.withValues(alpha: .45)))
          else
            ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 70, sigmaY: 70),
              child: Transform.scale(scale: 1.3, child: Opacity(opacity: .55, child: NetImage(url: url))),
            ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x99121212), Color(0xE6121212)],
              ),
            ),
          ),
        ]),
      );
}

class _Cover extends StatelessWidget {
  const _Cover({required this.track});
  final MusicTrack track;

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: 1,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 420),
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: ScaleTransition(scale: Tween(begin: .94, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)), child: child),
          ),
          child: Container(
            key: ValueKey(track.id),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
            ),
            child: Hero(tag: 'music/art', child: Artwork(url: track.coverUrl, radius: 18)),
          ),
        ),
      );
}

class _Info extends StatelessWidget {
  const _Info({required this.track});
  final MusicTrack track;

  @override
  Widget build(BuildContext context) {
    final p = MusicPlayer.instance;
    return Column(children: [
      Text(track.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, letterSpacing: -.6, height: 1.15)),
      const SizedBox(height: 6),
      Pressable(
        onTap: track.artistId.isEmpty
            ? null
            : () {
                final nav = Navigator.of(context);
                final under = nav.context;
                nav.maybePop();
                Future.delayed(const Duration(milliseconds: 380), () {
                  if (under.mounted) openArtist(under, track.artistId, track.artist);
                });
              },
        builder: (context, hovered, _) => Text(track.artist,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: hovered ? VesperDark.text : accentOf(context))),
      ),
      const SizedBox(height: 6),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        LikeButton(track: track, size: 24),
        const SizedBox(width: 6),
        IconButton(
          tooltip: 'Add to playlist',
          iconSize: 22,
          color: VesperDark.textDim,
          onPressed: () => showAddToPlaylist(context, [track]),
          icon: const Icon(Icons.playlist_add_rounded),
        ),
        IconButton(
          tooltip: 'Start radio from this song',
          iconSize: 21,
          color: VesperDark.textDim,
          onPressed: () => MusicPlayer.instance.startRadio(track),
          icon: const Icon(Icons.sensors_rounded),
        ),
      ]),
      if (p.error != null) ...[
        const SizedBox(height: 6),
        Text(p.error!, style: TextStyle(fontSize: 12, color: accentHotOf(context))),
      ],
    ]);
  }
}

class _Seek extends StatefulWidget {
  const _Seek({required this.player});
  final MusicPlayer player;

  @override
  State<_Seek> createState() => _SeekState();
}

class _SeekState extends State<_Seek> {
  double? _drag;

  @override
  Widget build(BuildContext context) => DpadSeekStop(
        position: () => widget.player.position.value,
        duration: () => widget.player.duration.value,
        onSeek: (to) => widget.player.seek(to),
        stepSeconds: () => 5,
        builder: _bar,
      );

  Widget _bar(BuildContext context, Duration? sentTo) => ValueListenableBuilder<Duration>(
        valueListenable: widget.player.duration,
        builder: (context, total, _) => ValueListenableBuilder<Duration>(
          valueListenable: widget.player.position,
          builder: (context, pos, _) {
            final max = total.inMilliseconds.toDouble().clamp(1.0, double.infinity);
            final value = (_drag ?? sentTo?.inMilliseconds.toDouble() ?? pos.inMilliseconds.toDouble()).clamp(0.0, max);
            const style = TextStyle(fontSize: 11.5, color: VesperDark.textDim, fontFeatures: [FontFeature.tabularFigures()]);
            return Column(children: [
              SliderTheme(
                data: SliderThemeData(
                  trackHeight: 4,
                  activeTrackColor: accentOf(context),
                  inactiveTrackColor: Colors.white.withValues(alpha: .14),
                  thumbColor: Colors.white,
                  overlayColor: accentOf(context).withValues(alpha: .15),
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                  trackShape: const RoundedRectSliderTrackShape(),
                ),
                child: Slider(
                  value: value,
                  max: max,
                  onChanged: (v) => setState(() => _drag = v),
                  onChangeEnd: (v) {
                    widget.player.seek(Duration(milliseconds: v.round()));
                    setState(() => _drag = null);
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(children: [
                  Text(fmtClock(Duration(milliseconds: value.round())), style: style),
                  const Spacer(),
                  Text(fmtClock(total), style: style),
                ]),
              ),
            ]);
          },
        ),
      );
}

class _Transport extends StatelessWidget {
  const _Transport({required this.player});
  final MusicPlayer player;

  @override
  Widget build(BuildContext context) {
    final p = player;
    Widget side(IconData icon, String label, bool on, VoidCallback onTap) => IconButton(
          tooltip: label,
          onPressed: onTap,
          iconSize: 22,
          color: on ? accentOf(context) : VesperDark.textDim,
          icon: Icon(icon),
        );
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      side(Icons.shuffle_rounded, 'Shuffle', p.shuffle, p.toggleShuffle),
      const SizedBox(width: 10),
      IconButton(tooltip: 'Previous', onPressed: p.previous, iconSize: 34, icon: const Icon(Icons.skip_previous_rounded)),
      const SizedBox(width: 10),
      DpadStart(
        child: PlayBubble(
          onTap: () {
            if (!p.resolving && !p.buffering) p.toggle();
          },
          size: 66,
          playing: p.playing,
          loading: p.resolving || p.buffering,
        ),
      ),
      const SizedBox(width: 10),
      IconButton(tooltip: 'Next', onPressed: p.next, iconSize: 34, icon: const Icon(Icons.skip_next_rounded)),
      const SizedBox(width: 10),
      side(
        p.repeat == LoopMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
        switch (p.repeat) { LoopMode.off => 'Repeat', LoopMode.all => 'Repeat all', LoopMode.one => 'Repeat one' },
        p.repeat != LoopMode.off,
        p.cycleRepeat,
      ),
    ]);
  }
}

class _Volume extends StatelessWidget {
  const _Volume({required this.player});
  final MusicPlayer player;

  @override
  Widget build(BuildContext context) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(player.volume == 0 ? Icons.volume_off_rounded : Icons.volume_down_rounded, size: 18, color: VesperDark.textDim),
        SizedBox(
          width: 180,
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              activeTrackColor: Colors.white.withValues(alpha: .8),
              inactiveTrackColor: Colors.white.withValues(alpha: .14),
              thumbColor: Colors.white,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5),
            ),
            child: DpadSlider(
              value: player.volume,
              max: 100,
              step: 5,
              onChanged: player.setVolume,
              child: Slider(value: player.volume, max: 100, onChanged: player.setVolume),
            ),
          ),
        ),
        const Icon(Icons.volume_up_rounded, size: 18, color: VesperDark.textDim),
      ]);
}

class _LyricsView extends StatefulWidget {
  const _LyricsView({super.key, required this.track});
  final MusicTrack track;

  @override
  State<_LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<_LyricsView> {
  final _p = MusicPlayer.instance;
  late final Future<LyricsData> _future = _p.lyricsFor(widget.track);
  final _keys = <GlobalKey>[];
  List<SyncedLyricLine> _lines = const [];
  int _current = -1;
  final _hands = FollowHold();

  @override
  void initState() {
    super.initState();
    _p.position.addListener(_follow);
  }

  @override
  void dispose() {
    _p.position.removeListener(_follow);
    super.dispose();
  }

  void _follow() {
    if (_lines.isEmpty) return;
    final pos = _p.position.value + const Duration(milliseconds: 250);
    var i = -1;
    for (var j = 0; j < _lines.length; j++) {
      if (_lines[j].timestamp <= pos) {
        i = j;
      } else {
        break;
      }
    }
    if (i == _current) return;
    setState(() => _current = i);
    final ctx = i >= 0 && !_hands.held ? _keys[i].currentContext : null;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, alignment: .4, duration: const Duration(milliseconds: 450), curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<LyricsData>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return Center(child: SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2, color: accentOf(context))));
          }
          final d = snap.data;
          final synced = d != null && d.isSynced && d.syncedLines.isNotEmpty;
          if (d == null || (!synced && d.plainLyrics.trim().isEmpty)) {
            return const EmptyState(icon: Icons.lyrics_outlined, title: 'No lyrics', body: "We couldn't find lyrics for this song.");
          }
          if (!synced) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 40),
              child: Text(d.plainLyrics, style: const TextStyle(fontSize: 17, height: 1.7, fontWeight: FontWeight.w600, color: Color(0xFFDCDCDC))),
            );
          }
          if (!identical(_lines, d.syncedLines)) {
            _lines = d.syncedLines;
            _keys
              ..clear()
              ..addAll(List.generate(_lines.length, (_) => GlobalKey()));
          }
          return EdgeFade(
            shader: (r) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
              stops: [0, .1, .85, 1],
            ).createShader(r),
            child: _hands.watch(
              child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 40, 20, 200),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (var i = 0; i < _lines.length; i++)
                  Pressable(
                    key: _keys[i],
                    onTap: () {
                      _hands.release();
                      _p.seek(_lines[i].timestamp);
                    },
                    builder: (context, hovered, _) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 260),
                        style: DefaultTextStyle.of(context).style.merge(TextStyle(
                          fontSize: i == _current ? 24 : 20,
                          height: 1.3,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -.4,
                          color: i == _current
                              ? VesperDark.text
                              : hovered
                                  ? Colors.white.withValues(alpha: .7)
                                  : Colors.white.withValues(alpha: i < _current ? .35 : .45),
                        )),
                        child: Text(_lines[i].text.isEmpty ? '♪' : _lines[i].text),
                      ),
                    ),
                  ),
              ]),
              ),
            ),
          );
        },
      );
}

class _QueueView extends StatelessWidget {
  const _QueueView({super.key});

  @override
  Widget build(BuildContext context) {
    final p = MusicPlayer.instance;
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final up = p.upNext;
        if (up.isEmpty) {
          return const EmptyState(icon: Icons.queue_music_rounded, title: 'Nothing up next', body: 'Use "Play next" or "Add to queue" on any song.');
        }
        return ReorderableListView.builder(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 40),
          buildDefaultDragHandles: false,
          itemCount: up.length,
          // ignore: deprecated_member_use
          onReorder: reorderTo((from, to) => p.reorder(p.index + 1 + from, p.index + 1 + to)),
          itemBuilder: (context, i) {
            final t = up[i];
            return Pressable(
              key: ValueKey('q/$i/${t.id}'),
              onTap: () => p.jumpTo(p.index + 1 + i),
              builder: (context, hovered, _) => Container(
                height: 58,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: Colors.white.withValues(alpha: hovered ? .06 : 0),
                ),
                child: Row(children: [
                  ReorderableDragStartListener(
                    index: i,
                    child: const MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: Padding(padding: EdgeInsets.all(6), child: Icon(Icons.drag_indicator_rounded, size: 18, color: VesperDark.textFaint)),
                    ),
                  ),
                  Artwork(url: t.coverUrl, size: 40, radius: 6),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: VesperDark.textDim)),
                    ]),
                  ),
                  if (p.autoIds.contains(t.id))
                    Container(
                      margin: const EdgeInsets.only(left: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(5), color: Colors.white.withValues(alpha: .08)),
                      child: const Text('Autoplay', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: VesperDark.textFaint)),
                    ),
                  IconButton(
                    tooltip: 'Remove',
                    iconSize: 16,
                    color: VesperDark.textFaint,
                    onPressed: () => p.removeAt(p.index + 1 + i),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ]),
              ),
            );
          },
        );
      },
    );
  }
}
