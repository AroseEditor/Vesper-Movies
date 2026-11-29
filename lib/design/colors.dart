import 'package:flutter/material.dart';

abstract final class VesperColors {
  static const canvas = Color(0xFF07080C);
  static const canvasDeep = Color(0xFF0B0D13);
  static const player = Color(0xFF000000);
  static const surface = Color(0xFF0E1016);
  static const surfaceRaised = Color(0xFF171920);
  static const surfaceHover = Color(0xFF20232D);
  static const divider = Color(0x14FFFFFF);
  static const dividerStrong = Color(0x29FFFFFF);

  static const textPrimary = Color(0xFFF8F7F4);
  static const textHover = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xFFBBBEC4);
  static const textTertiary = Color(0xFF9598A0);

  static const accent = Color(0xFFFFA750);
  static const accentAlt = Color(0xFFFFC98A);
  static const accentDeep = Color(0xFFE8832B);
  static const star = Color(0xFFFDCE4E);

  static const danger = Color(0xFFF9786A);
  static const warning = Color(0xFFFFA750);
  static const success = Color(0xFF66DA85);

  static const scrim = Color(0xCC000000);

  static const heroFade = LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: [Color(0xF207080C), Color(0x9907080C), Color(0x0007080C)],
    stops: [0.0, 0.45, 1.0],
  );

  static const heroBottomFade = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [Color(0xFF07080C), Color(0x0007080C)],
    stops: [0.0, 0.85],
  );

  static const brandSweep = LinearGradient(
    begin: Alignment.bottomLeft,
    end: Alignment.topRight,
    colors: [accentDeep, accent, accentAlt],
  );
}
