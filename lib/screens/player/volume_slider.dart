import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/theme.dart';
import '../../mpv/mpv.dart' show Player;


const double fullVolume = 100;

double volumeTopOf(Player player) => playersHaveVolume ? player.maxVolume : fullVolume;

bool volumeBoosted(double volume) => volume.round() > fullVolume;

double snapToFullVolume(double volume, double top) {
  if (top <= fullVolume) return volume;
  return (volume - fullVolume).abs() < 3 ? fullVolume : volume;
}

class VolumeSlider extends StatelessWidget {
  const VolumeSlider({super.key, required this.volume, required this.max, required this.onChanged});
  final double volume;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = SliderTheme.of(context);
    final boost = max > fullVolume;
    return SliderTheme(
      data: theme.copyWith(
        trackShape: VolumeTrackShape(mark: boost ? fullVolume / max : null),
        thumbColor: boost && volumeBoosted(volume) ? VesperColors.accent : theme.thumbColor,
      ),
      child: Slider(
        value: volume.clamp(0.0, max),
        max: max,
        semanticFormatterCallback: (v) => 'Volume ${v.round()}%',
        onChanged: (v) => onChanged(snapToFullVolume(v, max)),
      ),
    );
  }
}

class VolumeTrackShape extends RoundedRectSliderTrackShape {
  const VolumeTrackShape({this.mark, this.boost});

  final double? mark;
  final Color? boost;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );
    final mark = this.mark;
    final height = sliderTheme.trackHeight ?? 0;
    if (mark == null || height <= 0) return;
    final track = getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme, isEnabled: isEnabled, isDiscrete: isDiscrete);
    final ltr = textDirection == TextDirection.ltr;
    final x = ltr ? track.left + track.width * mark : track.right - track.width * mark;
    final past = ltr ? thumbCenter.dx > x : thumbCenter.dx < x;
    final canvas = context.canvas;
    if (past) {
      final top = track.top - additionalActiveTrackHeight / 2;
      final bottom = track.bottom + additionalActiveTrackHeight / 2;
      canvas.drawRRect(
        RRect.fromLTRBR(math.min(x, thumbCenter.dx), top, math.max(x, thumbCenter.dx), bottom, Radius.circular((bottom - top) / 2)),
        Paint()..color = boost ?? VesperColors.accent,
      );
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(x, track.center.dy), width: 2, height: height + 8), const Radius.circular(1)),
      Paint()..color = Colors.white.withValues(alpha: past ? 1 : .8),
    );
  }
}

class LevelBar extends StatelessWidget {
  const LevelBar({super.key, required this.value, this.mark});
  final double value;
  final double? mark;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 12,
    width: double.infinity,
    child: CustomPaint(painter: _LevelBarPainter(value.clamp(0.0, 1.0), mark)),
  );
}

class _LevelBarPainter extends CustomPainter {
  const _LevelBarPainter(this.value, this.mark);
  final double value;
  final double? mark;

  static const _height = 4.0;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final bar = Rect.fromLTWH(0, cy - _height / 2, size.width, _height);
    const radius = Radius.circular(_height / 2);
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(bar, radius));
    canvas.drawRect(bar, Paint()..color = Colors.white.withValues(alpha: .22));
    final end = size.width * value;
    final mark = this.mark;
    final at = mark == null ? null : size.width * mark;
    canvas.drawRect(Rect.fromLTRB(0, bar.top, at == null ? end : math.min(end, at), bar.bottom), Paint()..color = Colors.white);
    if (at != null && end > at) canvas.drawRect(Rect.fromLTRB(at, bar.top, end, bar.bottom), Paint()..color = VesperColors.accent);
    canvas.restore();
    if (at != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(at, cy), width: 2, height: _height + 8), const Radius.circular(1)),
        Paint()..color = Colors.white.withValues(alpha: end > at ? 1 : .8),
      );
    }
  }

  @override
  bool shouldRepaint(_LevelBarPainter old) => old.value != value || old.mark != mark;
}
