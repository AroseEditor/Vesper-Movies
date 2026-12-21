import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/iptv/m3u_models.dart';
import '../../services/iptv/hardcoded_channels.dart';
import 'live_favorites.dart';
import 'live_tv.dart';

@immutable
class SmartChannelRule {
  const SmartChannelRule({
    required this.id,
    required this.label,
    required this.keywords,
  });

  final String id;
  final String label;
  final List<String> keywords;

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'keywords': keywords,
  };

  static SmartChannelRule? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}'.trim();
    final label = '${raw['label'] ?? ''}'.trim();
    final kw = [
      for (final x in (raw['keywords'] is List ? raw['keywords'] as List : const []))
        if ('$x'.trim().isNotEmpty) '$x'.trim(),
    ];
    if (id.isEmpty || label.isEmpty || kw.isEmpty) return null;
    return SmartChannelRule(id: id, label: label, keywords: kw);
  }
}

class LiveSmartChannels {
  static const _prefsKey = 'live_tv_smart_keywords';
  static final rules = ValueNotifier<List<SmartChannelRule>>(const []);
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final list = json.decode(raw);
      if (list is List) {
        rules.value = [for (final item in list) ?SmartChannelRule.fromJson(item)];
      }
    } catch (_) {}
  }

  static Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, json.encode([for (final r in rules.value) r.toJson()]));
    } catch (_) {}
  }

  static void addRule(String label, List<String> keywords) {
    final cleanLabel = label.trim();
    final cleanKw = [
      for (final k in keywords)
        if (k.trim().isNotEmpty) k.trim(),
    ];
    if (cleanLabel.isEmpty || cleanKw.isEmpty) return;
    final id = cleanLabel.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    final next = [
      for (final r in rules.value)
        if (r.id != id) r,
      SmartChannelRule(id: id.isEmpty ? '${DateTime.now().microsecondsSinceEpoch}' : id, label: cleanLabel, keywords: cleanKw),
    ];
    rules.value = next;
    _save();
  }

  static void removeRule(String id) {
    rules.value = [for (final r in rules.value) if (r.id != id) r];
    _save();
  }

  static bool matchesFeatured(SmartChannelRule rule, HardcodedChannel c) {
    final haystack = '${c.name} ${c.short} ${c.category} ${c.keywords.join(' ')}';
    return HardcodedChannels.matches(haystack, rule.keywords);
  }

  static List<LiveItem> matchingItems(
    SmartChannelRule rule, {
    Iterable<M3uPlaylist> playlists = const [],
    Iterable<FavoriteChannel> favorites = const [],
  }) {
    final seen = <String>{};
    final out = <LiveItem>[];
    for (final f in favorites) {
      if (HardcodedChannels.matches('${f.title} ${f.from ?? ''}', rule.keywords) && seen.add(f.url)) {
        out.add(LiveItem.favorite(f));
      }
    }
    for (final pl in playlists) {
      for (final ch in pl.channels) {
        if (HardcodedChannels.matches('${ch.name} ${ch.group} ${ch.tvgName}', rule.keywords) && seen.add(ch.url)) {
          out.add(LiveItem.m3u(ch, playlist: pl.name));
        }
      }
    }
    return out;
  }
}
