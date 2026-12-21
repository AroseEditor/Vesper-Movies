import 'package:flutter/material.dart';

import 'theme.dart';

class ThemeAccent extends InheritedWidget {
  const ThemeAccent({super.key, required this.color, required super.child});
  final Color color;

  static ThemeAccent? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ThemeAccent>();

  @override
  bool updateShouldNotify(ThemeAccent old) => old.color != color;
}

Widget withThemeAccent(Widget? child) => Builder(
  builder: (context) => ThemeAccent(color: Theme.of(context).colorScheme.primary, child: child ?? const SizedBox.shrink()),
);

Color accentOf(BuildContext context) => ThemeAccent.maybeOf(context)?.color ?? VesperColors.accent;

Color accentHotOf(BuildContext context) => VesperColors.deeper(accentOf(context));

Color onAccentOf(BuildContext context) => accentOf(context).computeLuminance() > .3 ? Colors.black : Colors.white;
