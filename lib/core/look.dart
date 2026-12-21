import 'package:flutter/widgets.dart';

import 'theme.dart';

abstract final class Look {
  static const tag = 8.0;
  static const chip = 12.0;
  static const control = 16.0;
  static const card = 18.0;
  static const panel = 26.0;
  static const sheet = 34.0;

  static double inside(double outer, double gap) => (outer - gap).clamp(4.0, outer);

  static Color get fill => VesperColors.ink.withValues(alpha: .07);
  static Color get fillHover => VesperColors.ink.withValues(alpha: .13);
  static Color get fillStrong => VesperColors.ink.withValues(alpha: .18);

  static Color fillFor(bool lit) => lit ? fillHover : fill;

  static Color get overlay => VesperColors.surfaceHi;

  static TextStyle display(double size) => TextStyle(fontSize: size, height: 1.0, fontWeight: FontWeight.w800, letterSpacing: -size * .038);
  static const heading = TextStyle(fontSize: 21, height: 1.15, fontWeight: FontWeight.w700, letterSpacing: -.55);
  static const headingSmall = TextStyle(fontSize: 18, height: 1.15, fontWeight: FontWeight.w700, letterSpacing: -.4);
  static const label = TextStyle(fontSize: 14, height: 1.2, fontWeight: FontWeight.w600, letterSpacing: -.1);

  static const quick = Duration(milliseconds: 140);
  static const move = Duration(milliseconds: 320);
  static const curve = Curves.easeOutCubic;
}

class Visor extends StatelessWidget {
  const Visor({super.key, this.on = true, this.length = 22, this.thickness = 3, this.axis = Axis.horizontal, this.color});
  final bool on;
  final double length, thickness;
  final Axis axis;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final across = axis == Axis.horizontal;
    final now = on ? length : 0.0;
    return SizedBox(
      width: across ? length : thickness,
      height: across ? thickness : length,
      child: Center(
        child: AnimatedContainer(
          duration: Look.move,
          curve: Look.curve,
          width: across ? now : thickness,
          height: across ? thickness : now,
          decoration: BoxDecoration(color: color ?? VesperColors.accent, borderRadius: BorderRadius.circular(thickness / 2)),
        ),
      ),
    );
  }
}
