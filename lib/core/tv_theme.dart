import 'package:flutter/material.dart';

import 'lean.dart';
import 'platform/platform_detector.dart' show PlatformDetector;

bool get tvLook => PlatformDetector.isTV();

@immutable
class TvTheme extends ThemeExtension<TvTheme> {
  const TvTheme({
    required this.border,
    required this.borderVariant,
    this.borderWidth = 3,
    this.cardScale = 1.1,
    this.surfaceScale = 1.1,
    this.buttonScale = 1.1,
    this.listScale = 1.05,
  });

  final Color border;

  final Color borderVariant;

  final double borderWidth;

  final double cardScale, surfaceScale, buttonScale, listScale;

  static TvTheme? maybeOf(BuildContext context) => Theme.of(context).extension<TvTheme>();

  static Duration get colourChange => Lean.on ? Duration.zero : const Duration(milliseconds: 150);

  @override
  TvTheme copyWith({Color? border, Color? borderVariant, double? borderWidth}) => TvTheme(
        border: border ?? this.border,
        borderVariant: borderVariant ?? this.borderVariant,
        borderWidth: borderWidth ?? this.borderWidth,
        cardScale: cardScale,
        surfaceScale: surfaceScale,
        buttonScale: buttonScale,
        listScale: listScale,
      );

  @override
  TvTheme lerp(TvTheme? other, double t) => t < .5 || other == null ? this : other;
}

abstract final class BrandColors {
  static const ink = Color(0xFFF1F1F1);
  static const dark = Color(0xFF121212);
}

ColorScheme tvColorScheme({Color? seed}) {
  const mono = ColorScheme(
    brightness: Brightness.dark,
    primary: BrandColors.ink,
    onPrimary: BrandColors.dark,
    primaryContainer: Color(0xFF3A3A3A),
    onPrimaryContainer: BrandColors.ink,
    secondary: Color(0xFFC6C6C6),
    onSecondary: BrandColors.dark,
    secondaryContainer: Color(0xFF2E2E2E),
    onSecondaryContainer: BrandColors.ink,
    tertiary: Color(0xFFC6C6C6),
    onTertiary: BrandColors.dark,
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    surface: BrandColors.dark,
    onSurface: BrandColors.ink,
    onSurfaceVariant: Color(0xFFBDBDBD),
    surfaceContainerLowest: Color(0xFF0D0D0D),
    surfaceContainerLow: Color(0xFF1A1A1A),
    surfaceContainer: Color(0xFF1E1E1E),
    surfaceContainerHigh: Color(0xFF262626),
    surfaceContainerHighest: Color(0xFF303030),
    outline: Color(0xFF8E8E8E),
    outlineVariant: Color(0xFF3D3D3D),
    inverseSurface: BrandColors.ink,
    onInverseSurface: BrandColors.dark,
    inversePrimary: Color(0xFF3A3A3A),
    scrim: Colors.black,
    shadow: Colors.black,
  );
  if (seed == null) return mono;
  final tinted = ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark);
  return mono.copyWith(
    primary: tinted.primary,
    onPrimary: tinted.onPrimary,
    primaryContainer: tinted.primaryContainer,
    onPrimaryContainer: tinted.onPrimaryContainer,
    secondary: tinted.secondary,
    onSecondary: tinted.onSecondary,
    secondaryContainer: tinted.secondaryContainer,
    onSecondaryContainer: tinted.onSecondaryContainer,
    tertiary: tinted.tertiary,
    onTertiary: tinted.onTertiary,
  );
}

TvTheme tvThemeFor(ColorScheme scheme) => TvTheme(border: scheme.primary, borderVariant: scheme.outlineVariant);
