import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart' show SemanticsBinding;

import '../data/app_settings.dart';
import 'platform/device_channel.dart';
import 'platform/device_performance.dart';
import 'platform/platform_detector.dart' show PlatformDetector;

class FrameTimingReadout extends StatelessWidget {
  const FrameTimingReadout({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!PlatformDetector.isTV()) return child;
    return ValueListenableBuilder<bool>(
      valueListenable: AppSettings.frameTiming,
      builder: (context, on, app) => Stack(
        fit: StackFit.expand,
        alignment: Alignment.topLeft,
        children: [app!, if (on) const Positioned(top: 8, right: 8, width: 440, child: IgnorePointer(child: _Readout()))],
      ),
      child: child,
    );
  }
}

class _Readout extends StatefulWidget {
  const _Readout();

  @override
  State<_Readout> createState() => _ReadoutState();
}

class _ReadoutState extends State<_Readout> {
  Timer? _tick;
  String _line = '';

  @override
  void initState() {
    super.initState();
    _line = frameTimingLine();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      final line = frameTimingLine();
      if (mounted && line != _line) setState(() => _line = line);
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      PerformanceOverlay.allEnabled(),
      DecoratedBox(
        decoration: const BoxDecoration(color: Color(0xCC000000)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: Text(
            _line,
            style: (Theme.of(context).textTheme.bodySmall ?? const TextStyle()).copyWith(
              color: const Color(0xFFFFFFFF),
              fontSize: 11,
              height: 1.3,
              decoration: TextDecoration.none,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    ],
  );
}

@visibleForTesting
String frameTimingLine() {
  final parts = <String>[];
  final renderer = DevicePerformance.renderer, automatic = DevicePerformance.rendererAutomatic;
  if (renderer != null) parts.add(automatic == null || automatic == renderer ? renderer : '$renderer (picked; automatic: $automatic)');
  final cache = PaintingBinding.instance.imageCache;
  String mb(int bytes) => (bytes / (1 << 20)).toStringAsFixed(bytes < 10 << 20 ? 1 : 0);
  parts.add('pictures ${mb(cache.currentSizeBytes)} of ${mb(cache.maximumSizeBytes)} MB cached, ${cache.liveImageCount} in use');
  final view = WidgetsBinding.instance.platformDispatcher.implicitView;
  if (view != null) {
    final px = view.physicalSize, dpr = view.devicePixelRatio;
    parts.add('${px.width.round()}x${px.height.round()} px, ${(px.width / dpr).round()}x${(px.height / dpr).round()} @ ${dpr.toStringAsFixed(dpr == dpr.roundToDouble() ? 0 : 2)}x');
  }
  if (SemanticsBinding.instance.semanticsEnabled) parts.add('accessibility on');
  return parts.join('  ·  ');
}

void confirmRendererOnceDrawn() {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android || !PlatformDetector.isTV()) return;
  late final TimingsCallback once;
  once = (_) {
    SchedulerBinding.instance.removeTimingsCallback(once);
    deviceChannel.invokeMethod<void>('rendererStarted').ignore();
  };
  SchedulerBinding.instance.addTimingsCallback(once);
}
