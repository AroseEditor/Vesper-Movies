import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'models.dart';
import 'player/player.dart';
import 'player/video_rect_support.dart';

class Video extends StatefulWidget {
  final Player player;
  final Widget Function(BuildContext context)? controls;
  final Color backgroundColor;
  final ValueListenable<bool>? hasFirstFrame;

  const Video({
    super.key,
    required this.player,
    this.controls,
    this.backgroundColor = Colors.black,
    this.hasFirstFrame,
  });

  @override
  State<Video> createState() => _VideoState();
}

class _VideoState extends State<Video> {
  bool _hasSentRect = false;
  int _sentLeft = 0;
  int _sentTop = 0;
  int _sentRight = 0;
  int _sentBottom = 0;
  double _sentDevicePixelRatio = 0;
  bool _hasFirstFrame = false;
  StreamSubscription<void>? _playbackRestartSubscription;

  @override
  void initState() {
    super.initState();
    _hasFirstFrame = widget.hasFirstFrame?.value ?? false;
    widget.hasFirstFrame?.addListener(_syncExternalFirstFrame);
    _listenForPlaybackRestart();
  }

  @override
  void didUpdateWidget(covariant Video oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hasFirstFrame != widget.hasFirstFrame) {
      oldWidget.hasFirstFrame?.removeListener(_syncExternalFirstFrame);
      widget.hasFirstFrame?.addListener(_syncExternalFirstFrame);
      _listenForPlaybackRestart();
      _syncExternalFirstFrame();
    }
    if (oldWidget.player != widget.player) {
      _listenForPlaybackRestart();
      _syncExternalFirstFrame();
      _hasSentRect = false;
    }
  }

  @override
  void dispose() {
    widget.hasFirstFrame?.removeListener(_syncExternalFirstFrame);
    _playbackRestartSubscription?.cancel();
    super.dispose();
  }

  void _listenForPlaybackRestart() {
    _playbackRestartSubscription?.cancel();
    _playbackRestartSubscription = null;
    if (widget.hasFirstFrame != null) return;
    _playbackRestartSubscription = widget.player.streams.playbackRestart.listen((_) {
      _setHasFirstFrame(true);
    });
  }

  void _syncExternalFirstFrame() {
    final external = widget.hasFirstFrame;
    if (external == null) return;
    _setHasFirstFrame(external.value);
  }

  void _setHasFirstFrame(bool value) {
    if (_hasFirstFrame == value || !mounted) return;
    setState(() => _hasFirstFrame = value);
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _hasFirstFrame ? Colors.transparent : widget.backgroundColor,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _buildVideoSurface(),

          if (widget.controls != null) widget.controls!(context),
        ],
      ),
    );
  }

  Widget _buildVideoSurface() {
    if (widget.player is VideoRectSupport) {
      return LayoutBuilder(
        builder: (context, constraints) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _updateVideoRect(context, constraints);
          });
          return const SizedBox.expand();
        },
      );
    }
    return const SizedBox.expand();
  }

  void _updateVideoRect(BuildContext context, BoxConstraints _) {
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;

    final topLeft = renderBox.localToGlobal(Offset.zero);
    final bottomRight = renderBox.localToGlobal(renderBox.size.bottomRight(Offset.zero));
    final position = topLeft;
    final size = Size(bottomRight.dx - topLeft.dx, bottomRight.dy - topLeft.dy);
    final dpr = View.maybeOf(context)?.devicePixelRatio ?? MediaQuery.devicePixelRatioOf(context);

    final left = (position.dx * dpr).floor();
    final top = (position.dy * dpr).floor();
    final right = ((position.dx + size.width) * dpr).ceil();
    final bottom = ((position.dy + size.height) * dpr).ceil();

    if (_hasSentRect &&
        _sentLeft == left &&
        _sentTop == top &&
        _sentRight == right &&
        _sentBottom == bottom &&
        _sentDevicePixelRatio == dpr) {
      return;
    }

    _hasSentRect = true;
    _sentLeft = left;
    _sentTop = top;
    _sentRight = right;
    _sentBottom = bottom;
    _sentDevicePixelRatio = dpr;

    final player = widget.player as VideoRectSupport;
    player.setVideoRect(left: left, top: top, right: right, bottom: bottom, devicePixelRatio: dpr).catchError((
      Object e,
    ) {
      if (mounted &&
          _sentLeft == left &&
          _sentTop == top &&
          _sentRight == right &&
          _sentBottom == bottom &&
          _sentDevicePixelRatio == dpr) {
        _hasSentRect = false;
      }
      if (!player.errorController.isClosed) {
        player.errorController.add(PlayerError('Failed to set video rect: $e'));
      }
    });
  }
}
