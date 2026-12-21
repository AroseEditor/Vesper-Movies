import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../net.dart';

const defaultBadgesUrl = 'https://raw.githubusercontent.com/djgenesis/badges/refs/heads/main/gold_badges_complete.json';

@immutable
class SourceBadge {
  const SourceBadge({required this.id, required this.group, required this.name, required this.pattern, this.image, this.tag, this.text, this.border});
  final String id;
  final String group;
  final String name;
  final RegExp pattern;
  final String? image;
  final int? tag;
  final int? text;
  final int? border;
}

class BadgeGroup {
  const BadgeGroup(this.id, this.name, this.exclusive);
  final String id;
  final String name;
  final bool exclusive;
}

class Badges {
  static final groups = ValueNotifier<List<BadgeGroup>>(const []);
  static final list = ValueNotifier<List<SourceBadge>>(const []);
  static const _cacheKey = 'badges.cache';
  static bool _started = false;

  static void start() {
    if (_started) return;
    _started = true;
    unawaited(_init().whenComplete(_say));
  }

  static final _ready = Completer<void>();

  static Future<void> get ready => _started ? _ready.future : Future.value();

  static void _say() {
    if (!_ready.isCompleted) _ready.complete();
  }

  static Future<void> _init() async {
    final p = await SharedPreferences.getInstance();
    final cached = p.getString(_cacheKey);
    if (cached != null) {
      try {
        final j = json.decode(cached) as Map<String, dynamic>;
        if (j['url'] == _url) _apply(j['data'] as Map<String, dynamic>);
      } catch (_) {}
    }
    await _refresh();
  }

  static const _url = defaultBadgesUrl;

  static Future<void> _refresh() async {
    final url = _url;
    try {
      final r = await netClient.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return;
      final data = json.decode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      _apply(data);
      final p = await SharedPreferences.getInstance();
      await p.setString(_cacheKey, json.encode({'url': url, 'data': data}));
    } catch (_) {
    }
  }

  static int? _color(Object? v) {
    final s = '${v ?? ''}'.replaceFirst('#', '');
    if (s.length != 6 && s.length != 8) return null;
    final n = int.tryParse(s, radix: 16);
    if (n == null) return null;
    return s.length == 6 ? 0xFF000000 | n : ((n & 0xFF) << 24) | (n >> 8);
  }

  static (List<BadgeGroup>, List<SourceBadge>) _parse(Map<String, dynamic> j) {
    final gs = [
      for (final g in ((j['groups'] as List?) ?? const []).whereType<Map>())
        BadgeGroup(
          '${g['id']}',
          '${g['name'] ?? ''}',
          RegExp(r'resolution|source|channel|streaming|encoder|codec|depth|quality', caseSensitive: false).hasMatch('${g['name'] ?? ''}'),
        ),
    ];
    final bs = <SourceBadge>[];
    for (final f in ((j['filters'] as List?) ?? const []).whereType<Map>()) {
      if (f['isEnabled'] == false) continue;
      var p = '${f['pattern'] ?? ''}';
      if (p.isEmpty) continue;
      final insensitive = p.startsWith('(?i)');
      if (insensitive) p = p.substring(4);
      try {
        final image = '${f['imageURL'] ?? ''}';
        bs.add(SourceBadge(
          id: '${f['id']}',
          group: '${f['groupId'] ?? ''}',
          name: '${f['name'] ?? ''}',
          pattern: RegExp(p, caseSensitive: !insensitive, unicode: true),
          image: image.startsWith('http') ? Uri.encodeFull(Uri.decodeFull(image)) : null,
          tag: _color(f['tagColor']),
          text: _color(f['textColor']),
          border: _color(f['borderColor']),
        ));
      } catch (_) {
      }
    }
    return (gs, bs);
  }

  static void _apply(Map<String, dynamic> j) {
    final (gs, bs) = _parse(j);
    _memo.clear();
    groups.value = gs;
    list.value = bs;
    _memo.clear();
    _say();
  }

  static final _memo = <String, List<SourceBadge>>{};

  static List<SourceBadge> of(String text) => _memo[text] ??= () {
    final exclusive = {for (final g in groups.value) if (g.exclusive) g.id};
    final taken = <String>{};
    final out = <SourceBadge>[];
    for (final b in list.value) {
      if (exclusive.contains(b.group) && taken.contains(b.group)) continue;
      if (!b.pattern.hasMatch(text)) continue;
      out.add(b);
      taken.add(b.group);
    }
    return out;
  }();

  static Iterable<SourceBadge> languages(List<SourceBadge> badges) {
    final ids = {for (final g in groups.value) if (g.name.toLowerCase().contains('lang')) g.id};
    return badges.where((b) => ids.contains(b.group));
  }
}
