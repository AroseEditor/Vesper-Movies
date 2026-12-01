import 'package:flutter/material.dart';

import 'colors.dart';

abstract final class VesperType {
  static const _family = 'Inter';

  static const heroTitle = TextStyle(
    fontFamily: _family,
    fontSize: 48,
    height: 1.05,
    fontWeight: FontWeight.w900,
    letterSpacing: -1.0,
    color: VesperColors.textPrimary,
  );

  // ARVIO has one hero size, not a separate bigger desktop-only one —
  // device scaling is handled by InputMode.textScale. Kept as an alias so
  // existing `mode.isTouch ? heroTitle : display` call sites still compile;
  // Phase 4/5 collapses those down to plain `heroTitle`.
  static const display = heroTitle;

  static const sectionTitle = TextStyle(
    fontFamily: _family,
    fontSize: 20,
    height: 1.2,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.5,
    color: VesperColors.textPrimary,
  );

  static const cardTitle = TextStyle(
    fontFamily: _family,
    fontSize: 15,
    height: 1.25,
    fontWeight: FontWeight.w600,
    color: VesperColors.textPrimary,
  );

  static const body = TextStyle(
    fontFamily: _family,
    fontSize: 14,
    height: 1.5,
    fontWeight: FontWeight.w400,
    color: VesperColors.textSecondary,
  );

  static const bodyLarge = TextStyle(
    fontFamily: _family,
    fontSize: 18,
    height: 1.4,
    fontWeight: FontWeight.w500,
    color: VesperColors.textPrimary,
  );

  static const bodyStrong = TextStyle(
    fontFamily: _family,
    fontSize: 15,
    height: 1.5,
    fontWeight: FontWeight.w600,
    color: VesperColors.textPrimary,
  );

  static const meta = TextStyle(
    fontFamily: _family,
    fontSize: 11,
    height: 1.4,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.4,
    color: VesperColors.textTertiary,
  );

  static const label = TextStyle(
    fontFamily: _family,
    fontSize: 12,
    height: 1.2,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.4,
    color: VesperColors.textSecondary,
  );

  static const button = TextStyle(
    fontFamily: _family,
    fontSize: 14,
    height: 1.2,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.5,
    color: VesperColors.canvas,
  );

  static const badge = TextStyle(
    fontFamily: _family,
    fontSize: 9,
    height: 1.1,
    fontWeight: FontWeight.w700,
    color: VesperColors.textPrimary,
  );

  static TextStyle scaledForTv(TextStyle base) =>
      base.copyWith(fontSize: (base.fontSize ?? 14) * 1.25);
}
