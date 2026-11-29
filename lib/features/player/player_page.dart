import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';

import '../../design/colors.dart';
import '../../design/icons.dart';
import '../../design/motion.dart';
import '../../design/typography.dart';
import '../../design/widgets/focusable_item.dart';
import '../../player/pip.dart';
import '../../player/playback_engine.dart';
import '../../player/player_controller.dart';
import '../../player/player_intents.dart';
import '../../player/player_prefs.dart';
import '../../player/subtitle_style.dart';
import '../../shell/input_mode.dart';
import '../details/playback_session.dart';
import 'widgets/playback_overlays.dart';
import 'widgets/player_scrubber.dart';
import 'widgets/track_panel.dart';

typedef PlaybackProgress = void Function(Duration position, Duration duration, bool completed);

class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({super.key, this.onExit, this.onProgress});

  final VoidCallback? onExit;
  final PlaybackProgress? onProgress;

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends ConsumerState<PlayerPage> {
  final FocusNode _rootFocus = FocusNode(debugLabel: 'player');
  final FocusScopeNode _controlsScope = FocusScopeNode(debugLabel: 'player-controls');
  final FocusScopeNode _panelScope = FocusScopeNode(debugLabel: 'player-panel');
  final FocusNode _playFocus = FocusNode(debugLabel: 'player-play');

  Timer? _hideTimer;
  bool _controlsVisible = true;
  bool _controlsPainted = true;
  bool _fullscreen = false;
  PlayerPanel _panel = PlayerPanel.none;

  bool _wasMaximized = false;

  static bool get _isDesktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  Future<void> _toggleFullscreen() async {
    final next = !_fullscreen;
    if (mounted) setState(() => _fullscreen = next);
    await _applyFullscreen(next);
  }

  Future<void> _applyFullscreen(bool on) async {
    if (_isDesktop) {
      try {
        if (on) {
          _wasMaximized = await windowManager.isMaximized();
          if (_wasMaximized) await windowManager.unmaximize();
          await windowManager.setFullScreen(true);
        } else {
          await windowManager.setFullScreen(false);
          if (_wasMaximized) await windowManager.maximize();
          _wasMaximized = false;
        }
      } on Object catch (_) {
        return;
      }
      return;
    }

    await SystemChrome.setEnabledSystemUIMode(
      on ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    await SystemChrome.setPreferredOrientations(
      on
          ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : DeviceOrientation.values,
    );
  }

  Timer? _progressTimer;
  late final PlayerControllerNotifier _player;
  bool _tv = false;

  @override
  void initState() {
    super.initState();
    _player = ref.read(playerControllerProvider.notifier);
    unawaited(WakelockPlus.enable());
    _tv = ref.read(inputModeProvider).isTv;
    _restartHideTimer();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    unawaited(setPipEnabled(true));

    if (widget.onProgress != null) {
      _progressTimer = Timer.periodic(const Duration(seconds: 5), (_) => _reportProgress());
    }
  }

  void _reportProgress({bool completed = false}) {
    final report = widget.onProgress;
    if (report == null) return;

    final player = _player.engine;
    final position = player.state.position;
    final duration = player.state.duration;
    if (duration <= Duration.zero) return;

    report(position, duration, completed || player.state.completed);
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    unawaited(WakelockPlus.disable());
    unawaited(setPipEnabled(false));
    _hideTimer?.cancel();
    _reportProgress();
    _rootFocus.dispose();
    _controlsScope.dispose();
    _panelScope.dispose();
    _playFocus.dispose();
    if (_fullscreen) unawaited(_applyFullscreen(false));
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    if (_panel != PlayerPanel.none) return;
    _hideTimer = Timer(VesperMotion.osdHideDelay, () {
      if (!mounted) return;
      final engine = _player.engine;
      if (engine.state.duration <= Duration.zero) {
        _restartHideTimer();
        return;
      }
      setState(() => _controlsVisible = false);
      if (_tv) _rootFocus.requestFocus();
    });
  }

  void _focusControls() {
    if (!mounted) return;
    if (_playFocus.context != null) {
      _playFocus.requestFocus();
    } else {
      _controlsScope.requestFocus();
    }
  }

  void _showControls() {
    final wasHidden = !_controlsVisible;
    if (wasHidden) setState(() => _controlsVisible = _controlsPainted = true);
    _restartHideTimer();
    if (wasHidden && _tv) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusControls());
    }
  }

  void _toggleControls() {
    setState(() {
      _controlsVisible = !_controlsVisible;
      if (_controlsVisible) _controlsPainted = true;
    });
    _restartHideTimer();
  }

  void _controlsFadeEnded() {
    if (!mounted || _controlsVisible) return;
    setState(() => _controlsPainted = false);
  }

  void _openPanel(PlayerPanel panel) {
    setState(() {
      _panel = panel;
      _controlsVisible = true;
    });
    _hideTimer?.cancel();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _panelScope.requestFocus();
    });
  }

  void _closePanel() {
    setState(() => _panel = PlayerPanel.none);
    _restartHideTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusControls());
  }

  Map<ShortcutActivator, Intent> _shortcuts(InputMode mode) {
    if (_panel != PlayerPanel.none) return playerNavigationShortcuts;
    if (!mode.isTv) return playerShortcuts;
    return _controlsVisible ? playerNavigationShortcuts : playerTvIdleShortcuts;
  }

  void _exit() {
    if (_panel != PlayerPanel.none) {
      _closePanel();
      return;
    }
    if (_fullscreen) {
      unawaited(_toggleFullscreen());
      return;
    }
    final onExit = widget.onExit;
    if (onExit != null) {
      onExit();
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Map<Type, Action<Intent>> _actions(PlayerControllerNotifier controller) {
    return {
      TogglePlayIntent: CallbackAction<TogglePlayIntent>(
        onInvoke: (_) {
          unawaited(controller.togglePlay());
          _showControls();
          return null;
        },
      ),
      SeekIntent: CallbackAction<SeekIntent>(
        onInvoke: (intent) {
          unawaited(controller.seekBy(intent.delta));
          _showControls();
          return null;
        },
      ),
      SeekShortIntent: CallbackAction<SeekShortIntent>(
        onInvoke: (intent) {
          final length = ref.read(skipLengthProvider).duration;
          unawaited(controller.seekBy(intent.forward ? length : -length));
          _showControls();
          return null;
        },
      ),
      VolumeIntent: CallbackAction<VolumeIntent>(
        onInvoke: (intent) {
          unawaited(controller.nudgeVolume(intent.delta));
          _showControls();
          return null;
        },
      ),
      ToggleMuteIntent: CallbackAction<ToggleMuteIntent>(
        onInvoke: (_) {
          unawaited(controller.toggleMute());
          _showControls();
          return null;
        },
      ),
      SpeedIntent: CallbackAction<SpeedIntent>(
        onInvoke: (intent) {
          unawaited(controller.nudgeSpeed(intent.delta));
          _showControls();
          return null;
        },
      ),
      SubtitleDelayIntent: CallbackAction<SubtitleDelayIntent>(
        onInvoke: (intent) {
          unawaited(controller.nudgeSubtitleDelay(intent.deltaMs));
          _showControls();
          return null;
        },
      ),
      OpenPanelIntent: CallbackAction<OpenPanelIntent>(
        onInvoke: (intent) {
          _openPanel(intent.panel);
          return null;
        },
      ),
      ShowControlsIntent: CallbackAction<ShowControlsIntent>(
        onInvoke: (_) {
          _showControls();
          return null;
        },
      ),
      ToggleFullscreenIntent: CallbackAction<ToggleFullscreenIntent>(
        onInvoke: (_) {
          unawaited(_toggleFullscreen());
          _showControls();
          return null;
        },
      ),
      NextEpisodeIntent: CallbackAction<NextEpisodeIntent>(
        onInvoke: (_) {
          unawaited(ref.read(playbackSessionProvider.notifier).playNext());
          _showControls();
          return null;
        },
      ),
      ExitPlayerIntent: CallbackAction<ExitPlayerIntent>(
        onInvoke: (_) {
          _exit();
          return null;
        },
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(inputModeProvider);
    _tv = mode.isTv;
    final controller = _player;
    final state = ref.watch(playerControllerProvider);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exit();
      },
      child: Shortcuts(
        shortcuts: _shortcuts(mode),
        child: Actions(
          actions: _actions(controller),
          child: Focus(
            focusNode: _rootFocus,
            autofocus: true,
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent && _controlsVisible) _restartHideTimer();
              return KeyEventResult.ignored;
            },
            child: Scaffold(
              backgroundColor: VesperColors.player,
              body: MouseRegion(
                onHover: (_) {
                  if (mode.usesPointer) _showControls();
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    controller.engine.buildVideo(fit: ref.watch(videoFitProvider).boxFit),
                    if (!controller.engine.rendersSubtitles) const _CueOverlay(),
                    _GestureLayer(
                      mode: mode,
                      onTap: _toggleControls,
                      onSeek: (delta) {
                        unawaited(controller.seekBy(delta));
                        _showControls();
                      },
                    ),
                    const _StreamStatus(),
                    if (_controlsPainted)
                      AnimatedOpacity(
                        opacity: _controlsVisible ? 1 : 0,
                        duration: VesperMotion.normal,
                        curve: VesperMotion.enter,
                        onEnd: _controlsFadeEnded,
                        child: IgnorePointer(
                          ignoring: !_controlsVisible || _panel != PlayerPanel.none,
                          child: ExcludeFocus(
                            excluding:
                                !_controlsVisible ||
                                _panel != PlayerPanel.none ||
                                state.error != null,
                            child: FocusScope(
                              node: _controlsScope,
                              child: _Controls(
                                mode: mode,
                                fullscreen: _fullscreen,
                                playFocus: _playFocus,
                                onExit: _exit,
                                onOpenPanel: _openPanel,
                                onInteract: _showControls,
                                onToggleFullscreen: () => unawaited(_toggleFullscreen()),
                              ),
                            ),
                          ),
                        ),
                      ),
                    PlaybackOverlays(onInteract: _showControls),
                    if (_panel != PlayerPanel.none)
                      FocusScope(
                        node: _panelScope,
                        child: TrackPanel(
                          panel: _panel,
                          onClose: _closePanel,
                          onPanelChanged: (panel) => setState(() => _panel = panel),
                        ),
                      ),
                    if (state.notice != null && state.error == null) _Notice(text: state.notice!),
                    if (state.error != null)
                      FocusScope(
                        autofocus: true,
                        child: _PlayerError(
                          message: state.error!,
                          onExit: _exit,
                          onSources: () => unawaited(showSourceDialog(context, ref)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GestureLayer extends ConsumerWidget {
  const _GestureLayer({required this.mode, required this.onTap, required this.onSeek});

  final InputMode mode;
  final VoidCallback onTap;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!mode.isTouch) {
      return GestureDetector(behavior: HitTestBehavior.translucent, onTap: onTap);
    }

    final skip = ref.watch(skipLengthProvider).duration;

    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: onTap,
            onDoubleTap: () => onSeek(-skip),
          ),
        ),
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: onTap,
            onDoubleTap: () => onSeek(skip),
          ),
        ),
      ],
    );
  }
}

class _Controls extends ConsumerWidget {
  const _Controls({
    required this.mode,
    required this.fullscreen,
    required this.playFocus,
    required this.onExit,
    required this.onOpenPanel,
    required this.onInteract,
    required this.onToggleFullscreen,
  });

  final InputMode mode;
  final bool fullscreen;
  final FocusNode playFocus;
  final VoidCallback onExit;
  final ValueChanged<PlayerPanel> onOpenPanel;
  final VoidCallback onInteract;
  final VoidCallback onToggleFullscreen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(playerControllerProvider.notifier);
    final playerState = ref.watch(playerControllerProvider);
    final target = playerState.target;
    final session = ref.watch(playbackSessionProvider);
    final position = ref.watch(playerPositionProvider).value ?? Duration.zero;
    final duration = ref.watch(playerDurationProvider).value ?? Duration.zero;
    final playing =
        playerState.playingOverride ?? (ref.watch(playerPlayingProvider).value ?? false);
    final preload = ref.watch(playerControllerProvider.select((s) => s.preload));

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xB3000000), Color(0x00000000), Color(0xCC000000)],
          stops: [0.0, 0.42, 1.0],
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            _TopBar(target: target, onExit: onExit),
            Expanded(
              child: Center(
                child: preload.active
                    ? _PreloadPanel(
                        preload: preload,
                        onSkip: () {
                          unawaited(controller.skipPreload());
                          onInteract();
                        },
                      )
                    : const SizedBox.shrink(),
              ),
            ),
            _BottomBar(
              mode: mode,
              fullscreen: fullscreen,
              playing: playing,
              playFocus: playFocus,
              hasNextEpisode: session?.nextEpisode != null,
              isEpisode: session?.isEpisode ?? false,
              quality: session?.current?.quality,
              onToggleFullscreen: onToggleFullscreen,
              position: position,
              duration: duration,
              onSeek: (value) {
                unawaited(controller.seekTo(value));
                onInteract();
              },
              onSeekBy: (delta) {
                unawaited(controller.seekBy(delta));
                onInteract();
              },
              onTogglePlay: () {
                unawaited(controller.togglePlay());
                onInteract();
              },
              onNextEpisode: () {
                unawaited(ref.read(playbackSessionProvider.notifier).playNext());
                onInteract();
              },
              onOpenPanel: onOpenPanel,
            ),
          ],
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.target, required this.onExit});

  final PlaybackTarget? target;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 18, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          FocusableItem(
            onActivate: onExit,
            borderRadius: 22,
            scaleOnFocus: false,
            semanticLabel: 'Back',
            child: const Padding(
              padding: EdgeInsets.all(10),
              child: Icon(VesperIcons.back, size: 26),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  target?.title ?? '',
                  style: VesperType.bodyStrong.copyWith(fontSize: 17),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (target?.subtitle != null)
                  Text(
                    target!.subtitle!,
                    style: VesperType.meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const CloudSourceButton(),
        ],
      ),
    );
  }
}

class _BottomBar extends ConsumerWidget {
  const _BottomBar({
    required this.mode,
    required this.fullscreen,
    required this.playing,
    required this.playFocus,
    required this.hasNextEpisode,
    required this.isEpisode,
    required this.quality,
    required this.onToggleFullscreen,
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.onSeekBy,
    required this.onTogglePlay,
    required this.onNextEpisode,
    required this.onOpenPanel,
  });

  final InputMode mode;
  final bool fullscreen;
  final bool playing;
  final FocusNode playFocus;
  final bool hasNextEpisode;
  final bool isEpisode;
  final String? quality;
  final VoidCallback onToggleFullscreen;
  final Duration position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<Duration> onSeekBy;
  final VoidCallback onTogglePlay;
  final VoidCallback onNextEpisode;
  final ValueChanged<PlayerPanel> onOpenPanel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skip = ref.watch(skipLengthProvider).duration;

    return Padding(
      padding: EdgeInsets.fromLTRB(mode.isTouch ? 14 : 22, 0, mode.isTouch ? 14 : 22, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PlayerScrubber(
            position: position,
            duration: duration,
            onSeek: onSeek,
            compact: mode.isTouch,
            focusable: !mode.isTv,
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              _IconBtn(
                icon: playing ? VesperIcons.pause : VesperIcons.play,
                label: playing ? 'Pause' : 'Play',
                tv: mode.isTv,
                autofocus: true,
                focusNode: playFocus,
                onTap: onTogglePlay,
              ),
              _IconBtn(
                icon: VesperIcons.replay10,
                label: 'Back ${skip.inSeconds} seconds',
                tv: mode.isTv,
                onTap: () => onSeekBy(-skip),
              ),
              _IconBtn(
                icon: VesperIcons.forward10,
                label: 'Forward ${skip.inSeconds} seconds',
                tv: mode.isTv,
                onTap: () => onSeekBy(skip),
              ),
              if (hasNextEpisode)
                _IconBtn(
                  icon: VesperIcons.next,
                  label: 'Next episode',
                  tv: mode.isTv,
                  onTap: onNextEpisode,
                ),
              const _VolumeControl(),
              if (duration > Duration.zero) ...[
                const SizedBox(width: 4),
                _TimeText(position: position, duration: duration),
                if (!mode.isTouch) ...[
                  const SizedBox(width: 12),
                  _EndsAt(remaining: duration - position),
                ],
              ],
              const Spacer(),
              if (isEpisode)
                _IconBtn(
                  icon: VesperIcons.episodes,
                  label: 'Episodes',
                  tv: mode.isTv,
                  onTap: () => onOpenPanel(PlayerPanel.episodes),
                ),
              _IconBtn(
                icon: VesperIcons.subtitles,
                label: 'Subtitles',
                tv: mode.isTv,
                onTap: () => onOpenPanel(PlayerPanel.subtitles),
              ),
              _IconBtn(
                icon: VesperIcons.settings,
                label: 'Settings',
                tv: mode.isTv,
                badge: quality,
                onTap: () => onOpenPanel(PlayerPanel.settings),
              ),
              _IconBtn(
                icon: fullscreen ? VesperIcons.fullscreenExit : VesperIcons.fullscreen,
                label: fullscreen ? 'Leave full screen' : 'Full screen',
                tv: mode.isTv,
                onTap: onToggleFullscreen,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _IconBtn extends StatelessWidget {
  const _IconBtn({
    required this.icon,
    required this.label,
    required this.onTap,
    this.tv = false,
    this.autofocus = false,
    this.focusNode,
    this.badge,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool tv;
  final bool autofocus;
  final FocusNode? focusNode;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final size = tv ? 46.0 : 38.0;
    return FocusableItem(
      onActivate: onTap,
      autofocus: autofocus,
      focusNode: focusNode,
      borderRadius: size / 2,
      scaleOnFocus: false,
      semanticLabel: label,
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(icon, size: tv ? 24 : 21, color: VesperColors.textHover),
            if (badge != null && badge!.isNotEmpty)
              Positioned(
                right: 0,
                top: 2,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: VesperColors.accent,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    badge!,
                    style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: VesperColors.canvas,
                      height: 1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TimeText extends StatefulWidget {
  const _TimeText({required this.position, required this.duration});

  final Duration position;
  final Duration duration;

  @override
  State<_TimeText> createState() => _TimeTextState();
}

class _TimeTextState extends State<_TimeText> {
  bool _showRemaining = false;

  static String _clock(Duration value) {
    final h = value.inHours;
    final m = value.inMinutes.remainder(60).toString().padLeft(h > 0 ? 2 : 1, '0');
    final s = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final remaining = widget.duration - widget.position;
    final label = _showRemaining
        ? '-${_clock(remaining < Duration.zero ? Duration.zero : remaining)}'
        : '${_clock(widget.position)} / ${_clock(widget.duration)}';

    return FocusableItem(
      onActivate: () => setState(() => _showRemaining = !_showRemaining),
      borderRadius: 8,
      scaleOnFocus: false,
      semanticLabel: 'Playback time',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: Text(label, style: VesperType.meta.copyWith(color: VesperColors.textSecondary)),
      ),
    );
  }
}

class _EndsAt extends StatelessWidget {
  const _EndsAt({required this.remaining});

  final Duration remaining;

  static String _clock(DateTime value) {
    final hour24 = value.hour;
    final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
    final minute = value.minute.toString().padLeft(2, '0');
    return '$hour12:$minute ${hour24 >= 12 ? 'PM' : 'AM'}';
  }

  @override
  Widget build(BuildContext context) {
    final clamped = remaining < Duration.zero ? Duration.zero : remaining;
    final endsAt = DateTime.now().add(clamped);
    return Text(
      'Ends at ${_clock(endsAt)}',
      style: VesperType.meta.copyWith(color: VesperColors.textTertiary),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _VolumeControl extends ConsumerStatefulWidget {
  const _VolumeControl();

  @override
  ConsumerState<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends ConsumerState<_VolumeControl> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(inputModeProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final volume = ref.watch(
      playerControllerProvider.select((_) => controller.engine.state.volume),
    );
    final muted = volume <= 0;

    final button = _IconBtn(
      icon: muted ? VesperIcons.volumeMuted : VesperIcons.volume,
      label: muted ? 'Unmute' : 'Mute',
      tv: mode.isTv,
      onTap: () => unawaited(controller.toggleMute()),
    );

    if (!mode.usesPointer) return button;

    return MouseRegion(
      onEnter: (_) => setState(() => _expanded = true),
      onExit: (_) => setState(() => _expanded = false),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button,
          AnimatedContainer(
            duration: VesperMotion.fast,
            width: _expanded ? 84 : 0,
            child: _expanded
                ? SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                      overlayShape: SliderComponentShape.noOverlay,
                      activeTrackColor: VesperColors.textHover,
                      inactiveTrackColor: VesperColors.surfaceHover,
                      thumbColor: VesperColors.textHover,
                    ),
                    child: Slider(
                      value: volume.clamp(0, 100),
                      min: 0,
                      max: 100,
                      onChanged: (value) => unawaited(controller.setVolume(value)),
                    ),
                  )
                : null,
          ),
        ],
      ),
    );
  }
}

class _PlayerError extends StatelessWidget {
  const _PlayerError({required this.message, required this.onExit, required this.onSources});

  final String message;
  final VoidCallback onExit;
  final VoidCallback onSources;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: VesperColors.player.withValues(alpha: 0.92),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(VesperIcons.warning, size: 44, color: VesperColors.textTertiary),
              const SizedBox(height: 14),
              const Text('This stream would not play', style: VesperType.sectionTitle),
              const SizedBox(height: 8),
              Text(
                message,
                style: VesperType.body,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 22),
              FocusableItem(
                onActivate: onSources,
                autofocus: true,
                borderRadius: 6,
                scaleOnFocus: false,
                semanticLabel: 'Choose another source',
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                  decoration: BoxDecoration(
                    color: VesperColors.accent,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: const Text('Choose another source', style: VesperType.button),
                ),
              ),
              const SizedBox(height: 12),
              FocusableItem(
                onActivate: onExit,
                borderRadius: 6,
                scaleOnFocus: false,
                semanticLabel: 'Go back',
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                  decoration: BoxDecoration(
                    color: VesperColors.accent,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: const Text('Go back', style: VesperType.button),
                ),
              ),
              const SizedBox(height: 12),
              FocusableItem(
                onActivate: () {
                  Clipboard.setData(ClipboardData(text: message));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Error copied to clipboard'),
                      backgroundColor: VesperColors.surfaceRaised,
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
                borderRadius: 6,
                scaleOnFocus: false,
                semanticLabel: 'Copy error to clipboard',
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.transparent,
                    border: Border.all(color: VesperColors.divider),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: const Text('Copy error', style: VesperType.label),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreloadPanel extends StatelessWidget {
  const _PreloadPanel({required this.preload, required this.onSkip});

  final Preload preload;
  final VoidCallback onSkip;

  static String _clock(Duration value) {
    final minutes = value.inMinutes;
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Building your buffer',
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${_clock(preload.buffered)} of ${_clock(preload.target)} ready',
            style: const TextStyle(color: VesperColors.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: 18),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: preload.ratio == 0 ? null : preload.ratio,
              minHeight: 5,
              backgroundColor: const Color(0x33FFFFFF),
              valueColor: const AlwaysStoppedAnimation(VesperColors.accent),
            ),
          ),
          const SizedBox(height: 18),
          TextButton(
            onPressed: onSkip,
            style: TextButton.styleFrom(foregroundColor: VesperColors.textSecondary),
            child: const Text('Play now'),
          ),
        ],
      ),
    );
  }
}

Color _argb(String hex) => Color(int.parse(hex, radix: 16));

class _CueOverlay extends ConsumerWidget {
  const _CueOverlay();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = ref.watch(playerCuesProvider).value ?? '';
    final bitmaps = ref.watch(playerCueBitmapsProvider).value ?? const <CueBitmap>[];
    if (text.trim().isEmpty && bitmaps.isEmpty) return const SizedBox.shrink();

    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          return Stack(
            children: [
              if (text.trim().isNotEmpty) _TextCue(text: text),
              for (final bitmap in bitmaps)
                Positioned(
                  left: bitmap.left * constraints.maxWidth,
                  top: bitmap.top * constraints.maxHeight,
                  width: bitmap.width * constraints.maxWidth,
                  height: bitmap.height * constraints.maxHeight,
                  child: Image.memory(bitmap.bytes, fit: BoxFit.contain),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _TextCue extends ConsumerWidget {
  const _TextCue({required this.text});

  final String text;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(playerControllerProvider.select((s) => s.subtitleStyle));
    final height = MediaQuery.sizeOf(context).height;
    final fontSize = style.size.fontSize * height / 720;
    final colour = _argb(style.colour.argb);
    final background = style.background;
    final y = (style.position.clamp(50, 100) / 100) * 2 - 1;

    return Align(
      alignment: Alignment(0, y),
      child: Padding(
        padding: EdgeInsets.fromLTRB(24, 0, 24, height * 0.04),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: background == SubtitleBackground.box || background == SubtitleBackground.solid
                ? _argb(background.argb)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'Inter',
                color: colour,
                fontSize: fontSize,
                height: 1.25,
                fontWeight: FontWeight.w600,
                shadows: background == SubtitleBackground.shadow
                    ? const [
                        Shadow(color: Colors.black, blurRadius: 3, offset: Offset(1.5, 1.5)),
                        Shadow(color: Colors.black, blurRadius: 3, offset: Offset(-1.5, -1.5)),
                      ]
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StreamStatus extends ConsumerWidget {
  const _StreamStatus();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final buffering = ref.watch(playerBufferingProvider).value ?? false;
    final duration = ref.watch(playerDurationProvider).value ?? Duration.zero;
    final starting = duration <= Duration.zero;
    if (!buffering && !starting) return const SizedBox.shrink();

    return IgnorePointer(
      child: Align(
        alignment: const Alignment(0, -0.62),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 44,
              height: 44,
              child: CircularProgressIndicator(color: VesperColors.accent, strokeWidth: 3),
            ),
            const SizedBox(height: 14),
            Text(starting ? 'Starting stream' : 'Buffering', style: VesperType.body),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Align(
        alignment: const Alignment(0, 0.72),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 24),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            color: VesperColors.surfaceRaised,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(text, style: VesperType.body, textAlign: TextAlign.center),
        ),
      ),
    );
  }
}
