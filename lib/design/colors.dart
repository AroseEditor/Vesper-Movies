import 'package:flutter/material.dart';

abstract final class VesperColors {
  static const canvas = Color(0xFF000000);
  static const canvasDeep = Color(0xFF0D0D0D);
  static const player = Color(0xFF000000);
  static const surface = Color(0xFF0D0D0D);
  static const surfaceRaised = Color(0xFF1A1A1A);
  static const surfaceHover = Color(0xFF1A1A1A);
  static const divider = Color(0x29EDEDED);
  static const dividerStrong = Color(0x4DEDEDED);
  static const borderLight = Color(0x1FFFFFFF);
  static const borderMedium = Color(0x4DFFFFFF);

  static const textPrimary = Color(0xFFEDEDED);
  static const textHover = Color(0xFFFFFFFF);
  static const textSecondary = Color(0xB3EDEDED);
  static const textTertiary = Color(0x80EDEDED);
  static const textDisabled = Color(0x4DEDEDED);

  // Default/fallback accent — the real, user-selectable accent is dynamic,
  // see AccentColor.of(context) in accent_color.dart. This const stays for
  // contexts that must remain `const` (e.g. const widget trees).
  static const accent = Color(0xFFFFFFFF);

  static const chip = Color(0x1FEDEDED);
  static const chipFocus = Color(0x38EDEDED);
  static const railChipFocused = Color(0x29FFFFFF);
  static const railChipSelected = Color(0x0FFFFFFF);
  static const neutralGray = Color(0xFF4D4D4D);
  static const neutralGrayLight = Color(0xFFB3B3B3);

  static const star = Color(0xFFFFCD3C);
  static const imdbBadge = Color(0xFFF5C518);

  static const errorRed = Color(0xFFE74C3C);
  static const dangerRed = Color(0xFFDC2626);
  static const danger = errorRed;
  static const warning = Color(0xFFF39C12);
  static const success = Color(0xFF00D588);
  static const formatCyan = Color(0xFF06B6D4);
  static const formatDolbyVision = Color(0xFFEC4899);

  static const focusRing = Color(0xFFFFFFFF);
  static const focusGlow = Color(0x33FFFFFF);

  static const scrim = Color(0xCC000000);
  static const overlayScrim = Color(0xE6080808);

  // Settings-screen-local palette (deliberately desaturated vs. the main app)
  static const settingsCard = Color(0xFF101112);
  static const settingsCard2 = Color(0xFF16181A);
  static const settingsText = Color(0xFFEEF0F2);
  static const settingsMuted = Color(0xFFA3A9B0);
  static const settingsSoft = Color(0xFF7C838A);
  static const settingsOk = Color(0xFF3DDC97);
  static const settingsWarn = Color(0xFFF5B947);

  static const heroFade = LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: [Color(0xF2000000), Color(0x99000000), Color(0x00000000)],
    stops: [0.0, 0.45, 1.0],
  );

  static const heroBottomFade = LinearGradient(
    begin: Alignment.bottomCenter,
    end: Alignment.topCenter,
    colors: [Color(0xFF000000), Color(0x00000000)],
    stops: [0.0, 0.85],
  );

  // Brand wordmark sweep — relocated out of the nav bar (Phase 3), kept here
  // for the splash screen / Settings "About" row.
  static const brandSweep = LinearGradient(
    begin: Alignment.bottomLeft,
    end: Alignment.topRight,
    colors: [Color(0xFFE8832B), Color(0xFFFFA750), Color(0xFFFFC98A)],
  );
}
