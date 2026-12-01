import 'package:flutter/material.dart';

abstract final class VesperMotion {
  static const instant = Duration(milliseconds: 90);
  static const fast = Duration(milliseconds: 180);
  static const normal = Duration(milliseconds: 240);
  static const slow = Duration(milliseconds: 380);
  static const deliberate = Duration(milliseconds: 620);

  static const enter = Curves.easeOutCubic;
  static const exit = Curves.easeInCubic;
  static const standard = Curves.easeInOutCubic;
  static const emphasized = Cubic(0.2, 0.0, 0.0, 1.0);
  static const overshoot = Cubic(0.34, 1.3, 0.64, 1.0);

  static const focusScale = cardFocusScale;
  static const pressScale = 0.97;

  static const osdHideDelay = Duration(seconds: 3);
  static const scrollIntoViewAlignment = 0.08;

  // Exact values from ARVIO's AnimationConstants.kt / web CSS vocabulary —
  // used by the three-state focus system and anything matching it 1:1.
  static const focusFast = Duration(milliseconds: 150);
  static const focusScaleDuration = Duration(milliseconds: 105);
  static const emphasis = Duration(milliseconds: 300);
  static const imageCrossfade = Duration(milliseconds: 250);
  static const backdropDissolve = Duration(milliseconds: 200);
  static const staggerCard = Duration(milliseconds: 40);
  static const staggerSection = Duration(milliseconds: 80);

  static const easeOutArvio = Cubic(0.0, 0.0, 0.2, 1.0);
  static const fastOutSlowIn = Cubic(0.4, 0.0, 0.2, 1.0);
  static const smoothDecelerate = Cubic(0.1, 0.0, 0.3, 1.0);

  static const cardFocusScale = 1.05;
  static const railFocusScale = 1.12;

  static const focusRingWidth = 3.0;
  static const focusGlowRadius = 16.0;
  static const ambientGlowRadius = 8.0;
}
