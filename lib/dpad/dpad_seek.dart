import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'focusable_wrapper.dart';
import 'input_mode_tracker.dart';

class DpadSeekKeys {
  DpadSeekKeys({required this.position, required this.duration, required this.onSeek, required this.stepSeconds, this.onChanged});

  final Duration Function() position;
  final Duration Function() duration;
  final ValueChanged<Duration> onSeek;

  final int Function() stepSeconds;

  final VoidCallback? onChanged;

  int _held = 0;
  Timer? _idle;

  Duration? target;

  KeyEventResult handle(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.arrowLeft && key != LogicalKeyboardKey.arrowRight) return KeyEventResult.ignored;
    if (event is KeyUpEvent) {
      _held = 0;
      return KeyEventResult.handled;
    }
    _held = event is KeyRepeatEvent ? _held + 1 : 0;
    final total = duration();
    if (total <= Duration.zero) return KeyEventResult.handled;
    final step = Duration(seconds: stepSeconds() * (_held < 8 ? 1 : (_held < 24 ? 3 : 6)));
    final from = target ?? position();
    var to = key == LogicalKeyboardKey.arrowRight ? from + step : from - step;
    if (to < Duration.zero) to = Duration.zero;
    if (to > total) to = total;
    target = to;
    _idle?.cancel();
    _idle = Timer(const Duration(milliseconds: 900), () {
      target = null;
      onChanged?.call();
    });
    onSeek(to);
    onChanged?.call();
    return KeyEventResult.handled;
  }

  void reset() {
    _idle?.cancel();
    _held = 0;
    target = null;
  }

  void dispose() => _idle?.cancel();
}

class DpadSeekStop extends StatefulWidget {
  const DpadSeekStop({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.stepSeconds,
    required this.builder,
    this.borderRadius = 10,
    this.focusInset = const EdgeInsets.symmetric(horizontal: -4, vertical: 2),
  });

  final Duration Function() position;
  final Duration Function() duration;
  final ValueChanged<Duration> onSeek;
  final int Function() stepSeconds;
  final Widget Function(BuildContext context, Duration? target) builder;
  final double borderRadius;
  final EdgeInsets focusInset;

  @override
  State<DpadSeekStop> createState() => _DpadSeekStopState();
}

class _DpadSeekStopState extends State<DpadSeekStop> {
  late final _keys = DpadSeekKeys(
    position: () => widget.position(),
    duration: () => widget.duration(),
    onSeek: (to) => widget.onSeek(to),
    stepSeconds: () => widget.stepSeconds(),
    onChanged: () {
      if (mounted) setState(() {});
    },
  );

  @override
  void dispose() {
    _keys.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusableWrapper(
    onKeyEvent: _keys.handle,
    onFocusChange: (focused) {
      if (!focused) _keys.reset();
    },
    disableScale: true,
    borderRadius: widget.borderRadius,
    focusInset: widget.focusInset,
    child: ExcludeFocus(excluding: InputModeTracker.isKeyboardMode(context), child: widget.builder(context, _keys.target)),
  );
}

class DpadSlider extends StatelessWidget {
  const DpadSlider({
    super.key,
    required this.value,
    this.min = 0,
    required this.max,
    required this.step,
    required this.onChanged,
    required this.child,
    this.onSelect,
    this.borderRadius = 10,
    this.focusInset = const EdgeInsets.symmetric(horizontal: -4, vertical: 2),
  });

  final double value;
  final double min;
  final double max;
  final double step;
  final ValueChanged<double>? onChanged;

  final VoidCallback? onSelect;
  final Widget child;
  final double borderRadius;
  final EdgeInsets focusInset;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.arrowLeft && key != LogicalKeyboardKey.arrowRight) return KeyEventResult.ignored;
    if (event is KeyUpEvent || onChanged == null) return KeyEventResult.handled;
    final to = (value + (key == LogicalKeyboardKey.arrowRight ? step : -step)).clamp(min, max).toDouble();
    if (to != value) onChanged!(to);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => FocusableWrapper(
    canRequestFocus: onChanged != null,
    onKeyEvent: _onKey,
    onSelect: onSelect,
    disableScale: true,
    borderRadius: borderRadius,
    focusInset: focusInset,
    child: ExcludeFocus(excluding: InputModeTracker.isKeyboardMode(context), child: child),
  );
}
