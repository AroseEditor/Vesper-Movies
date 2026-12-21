import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/iptv/iptv_models.dart';

class PortalNames {
  static const _prefsKey = 'live_tv_portal_names';

  static final changes = ValueNotifier<int>(0);
  static Map<String, String> _names = {};
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_prefsKey);
      if (raw == null) return;
      _names = {
        for (final e in (json.decode(raw) as Map<String, dynamic>).entries)
          if (e.value is String) e.key: e.value as String,
        ..._names,
      };
      changes.value++;
    } catch (_) {
    }
  }

  static String? of(String portalKey) => _names[portalKey];

  static void set(String portalKey, String name) {
    final clean = name.trim();
    if (clean.isEmpty) {
      if (_names.remove(portalKey) == null) return;
    } else {
      if (_names[portalKey] == clean) return;
      _names[portalKey] = clean;
    }
    changes.value++;
    _save();
  }

  static Future<void> _save() async {
    try {
      await (await SharedPreferences.getInstance()).setString(_prefsKey, json.encode(_names));
    } catch (_) {
    }
  }

  @visibleForTesting
  static void debugReset() {
    _loaded = false;
    _names = {};
  }
}

String portalLabel(VerifiedPortal p) => PortalNames.of(p.key) ?? (p.name.isEmpty ? p.portal.url : p.name);
