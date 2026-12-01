import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum VesperAccent {
  white('White', Color(0xFFFFFFFF)),
  red('Red', Color(0xFFE74C3C)),
  orange('Orange', Color(0xFFF39C12)),
  yellow('Yellow', Color(0xFFFFCD3C)),
  green('Green', Color(0xFF00D588)),
  blue('Blue', Color(0xFF3B82F6)),
  indigo('Indigo', Color(0xFF6366F1)),
  violet('Violet', Color(0xFF8B5CF6));

  const VesperAccent(this.label, this.color);

  final String label;
  final Color color;
}

const _accentColorKey = 'pref.accent_color';

class AccentColorNotifier extends Notifier<VesperAccent> {
  @override
  VesperAccent build() {
    unawaited(_load());
    return VesperAccent.white;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString(_accentColorKey);
      for (final value in VesperAccent.values) {
        if (value.name == name) state = value;
      }
    } on Object {
      return;
    }
  }

  Future<void> set(VesperAccent value) async {
    state = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_accentColorKey, value.name);
    } on Object {
      return;
    }
  }
}

final accentColorProvider = NotifierProvider<AccentColorNotifier, VesperAccent>(
  AccentColorNotifier.new,
);

/// Reads the current accent color from a plain [BuildContext] for call sites
/// that aren't (yet) a Consumer/ConsumerStatefulWidget. This is a one-shot
/// read, not a live subscription — widgets that need to repaint immediately
/// when the user changes their accent color should watch
/// [accentColorProvider] directly instead.
abstract final class AccentColor {
  static Color of(BuildContext context) {
    try {
      return ProviderScope.containerOf(context).read(accentColorProvider).color;
    } on Object {
      return VesperAccent.white.color;
    }
  }
}
