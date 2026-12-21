import 'package:flutter/widgets.dart';

import '../data/app_settings.dart';
import 'platform/device_performance.dart';
import 'platform/platform_detector.dart' show PlatformDetector;

abstract final class Lean {
  static bool get on => debugOn ?? _on;
  static bool _on = false;

  static bool get weak => on && (debugWeak ?? DevicePerformance.isReduced);

  @visibleForTesting
  static bool? debugOn;

  @visibleForTesting
  static bool? debugWeak;

  static final changes = ValueNotifier<bool>(false);

  static void decide() {
    final was = _on;
    _on = switch (AppSettings.leanMotion.value) {
      'on' => true,
      'off' => false,
      _ => PlatformDetector.isTV(),
    };
    VesperBinding.reduceMotion = _on;
    changes.value = _on;
    if (was != _on) _buildAgain();
  }

  static void _buildAgain() {
    void visit(Element e) {
      e.markNeedsBuild();
      e.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(visit);
  }

  static void choose(bool lean) {
    AppSettings.leanMotion.set(lean ? 'on' : 'off');
    decide();
  }

  static Duration time(Duration full) => on ? Duration.zero : full;

  static AnimationController loop(AnimationController c, {bool reverse = false}) {
    if (!on) c.repeat(reverse: reverse);
    return c;
  }
}

class VesperBinding extends WidgetsFlutterBinding {
  static bool reduceMotion = false;

  static bool _made = false;

  static WidgetsBinding ensureInitialized() {
    if (!_made) {
      _made = true;
      WidgetsBinding? there;
      try {
        there = WidgetsBinding.instance;
      } catch (_) {
      }
      if (there == null) VesperBinding();
    }
    return WidgetsBinding.instance;
  }

  @override
  bool get disableAnimations => reduceMotion || super.disableAnimations;
}
