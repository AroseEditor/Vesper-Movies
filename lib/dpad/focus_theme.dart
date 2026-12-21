import 'package:flutter/material.dart';
import '../core/accent.dart';
import '../core/tv_theme.dart';
import '../core/platform/device_performance.dart';
import '../core/platform/platform_detector.dart';
import '../core/platform/tizen_tv.dart' show LinuxTv;

class FocusTheme {
  FocusTheme._();

  static const double focusScale = 1.02;
  static const double fullCardFocusScale = 1.03;

  static const double playerControlFocusScale = 1.12;
  static const double focusBorderWidth = 3;

  static double get ringBoost {
    if (!LinuxTv.isTv) return 1;
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final ratio = views.isEmpty ? 2.0 : views.first.devicePixelRatio;
    return ratio > 0 ? (2 / ratio).clamp(1.0, 2.0).toDouble() : 1;
  }

  static const EdgeInsets textLinkInset = EdgeInsets.symmetric(horizontal: -5, vertical: -2);
  static const double defaultBorderRadius = 8.0;
  static const double focusGlowInnerBlurRadius = 12;
  static const double focusGlowOuterBlurRadius = 26;
  static const double focusGlowSpreadRadius = 1;

  static Color getFocusBorderColor(BuildContext context) {
    return TvTheme.maybeOf(context)?.border ?? accentOf(context);
  }

  static Duration getAnimationDuration(BuildContext context) {
    if (DevicePerformance.isReduced) return Duration.zero;
    return const Duration(milliseconds: 150);
  }

  static Duration navigationScrollDuration() =>
      PlatformDetector.isAppleTV() ? const Duration(milliseconds: 500) : const Duration(milliseconds: 150);

  static BoxDecoration focusDecoration(
    BuildContext context, {
    required bool isFocused,
    double borderRadius = defaultBorderRadius,
    BorderRadius? radii,
    double borderStrokeAlign = BorderSide.strokeAlignInside,
    Color? color,
  }) {
    final focusColor = color ?? getFocusBorderColor(context);

    return BoxDecoration(
      borderRadius: radii ?? BorderRadius.circular(borderRadius),
      border: Border.all(
        color: isFocused ? focusColor : Colors.transparent,
        width: focusBorderWidth * ringBoost,
        strokeAlign: borderStrokeAlign,
      ),
    );
  }

  static List<BoxShadow> focusGlowShadows(Color color) {
    return [
      BoxShadow(
        color: color.withValues(alpha: 0.42),
        blurRadius: focusGlowInnerBlurRadius,
        spreadRadius: focusGlowSpreadRadius,
      ),
      BoxShadow(color: color.withValues(alpha: 0.22), blurRadius: focusGlowOuterBlurRadius),
    ];
  }

  static double get focusGlowExtent => focusGlowOuterBlurRadius * 2 + focusGlowSpreadRadius;

  static const Color onMediaFocusFill = Color(0x33FFFFFF);

  static BoxDecoration focusBackgroundDecoration(
    BuildContext context, {
    required bool isFocused,
    double borderRadius = defaultBorderRadius,
    BorderRadius? radii,
    Color? color,
  }) {
    return BoxDecoration(
      borderRadius: radii ?? BorderRadius.circular(borderRadius),
      color: isFocused ? color ?? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.2) : Colors.transparent,
    );
  }

}
