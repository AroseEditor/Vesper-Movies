import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/novel/novel.dart';

abstract final class NovelFavorites {
  static const _key = 'novel.favorites';
  static final items = ValueNotifier<List<Novel>>(const []);

  static Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      items.value = const [];
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        items.value = const [];
        return;
      }
      items.value = [for (final e in decoded) ?Novel.fromJson(e)];
    } catch (_) {
      items.value = const [];
    }
  }

  static bool contains(Novel n) => items.value.any((e) => e.id == n.id);

  static Future<void> toggle(Novel n) async {
    final cur = [...items.value];
    final idx = cur.indexWhere((e) => e.id == n.id);
    if (idx >= 0) {
      cur.removeAt(idx);
    } else {
      cur.insert(0, n);
    }
    items.value = cur;
    await _save();
  }

  static Future<void> updateMetadata(Novel n) async {
    final cur = [...items.value];
    final idx = cur.indexWhere((e) => e.id == n.id);
    if (idx < 0) return;
    cur[idx] = n;
    items.value = cur;
    await _save();
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode([for (final n in items.value) n.toJson()]));
  }


  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    if (items.value.isEmpty) await reload();
    return {
      for (final n in items.value) n.id: n.toJson().map((k, v) => MapEntry(k, v as dynamic)),
    };
  }

  static Future<void> syncApply(String id, Map<String, dynamic>? data) async {
    final cur = [...items.value];
    if (data == null) {
      cur.removeWhere((e) => e.id == id);
    } else {
      final parsed = Novel.fromJson(data);
      if (parsed == null) return;
      final idx = cur.indexWhere((e) => e.id == id);
      if (idx >= 0) {
        cur[idx] = parsed;
      } else {
        cur.insert(0, parsed);
      }
    }
    items.value = cur;
    await _save();
  }
}

@immutable
class NovelProgress {
  const NovelProgress({
    required this.novel,
    required this.chapterIndex,
    required this.scrollFraction,
    this.scrollOffset,
    this.chapterName,
    this.updatedAt = 0,
  });

  final Novel novel;
  final int chapterIndex;
  final double scrollFraction;
  final double? scrollOffset;
  final String? chapterName;
  final int updatedAt;

  Map<String, Object?> toJson() => {
    'novel': novel.toJson(),
    'chapterIndex': chapterIndex,
    'scrollFraction': scrollFraction,
    if (scrollOffset != null && scrollOffset! > 0) 'scrollOffset': scrollOffset,
    if (chapterName != null) 'chapterName': chapterName,
    't': updatedAt,
  };

  static NovelProgress? tryParse(Object? j) {
    if (j is! Map) return null;
    final novel = Novel.fromJson(j['novel']);
    if (novel == null) return null;
    final rawOffset = (j['scrollOffset'] as num?)?.toDouble();
    return NovelProgress(
      novel: novel,
      chapterIndex: (j['chapterIndex'] as num?)?.toInt() ?? 0,
      scrollFraction: ((j['scrollFraction'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
      scrollOffset: rawOffset != null && rawOffset.isFinite && rawOffset > 0 ? rawOffset : null,
      chapterName: j['chapterName'] as String?,
      updatedAt: (j['t'] as num?)?.toInt() ?? 0,
    );
  }
}

abstract final class NovelHistory {
  static const _key = 'novel.history';
  static final revision = ValueNotifier(0);
  static Map<String, Map<String, dynamic>>? _rowsCache;

  static Future<Map<String, Map<String, dynamic>>> _rows() async {
    if (_rowsCache != null) return _rowsCache!;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return _rowsCache = {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return _rowsCache = {};
      _rowsCache = {
        for (final e in decoded.entries)
          if (e.value is Map) '${e.key}': Map<String, dynamic>.from(e.value as Map),
      };
    } catch (_) {
      _rowsCache = {};
    }
    return _rowsCache!;
  }

  static void reload() {
    _rowsCache = null;
    revision.value++;
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(_rowsCache ?? const {}));
  }

  static Future<List<NovelProgress>> load() async {
    final rows = await _rows();
    final entries = rows.entries.toList()
      ..sort((a, b) => ((b.value['t'] as num?) ?? 0).compareTo((a.value['t'] as num?) ?? 0));
    return [for (final e in entries) ?NovelProgress.tryParse(e.value)];
  }

  static Future<NovelProgress?> forNovel(Novel n) async {
    final rows = await _rows();
    return NovelProgress.tryParse(rows[n.id]);
  }

  static Future<void> save(
    Novel n,
    int chapterIndex,
    double scrollFraction,
    List<NovelChapter> chapters, {
    double? scrollOffset,
  }) async {
    final chapterName = chapterIndex >= 0 && chapterIndex < chapters.length ? chapters[chapterIndex].name : null;
    final entry = NovelProgress(
      novel: n,
      chapterIndex: chapterIndex,
      scrollFraction: scrollFraction.clamp(0.0, 1.0),
      scrollOffset: scrollOffset != null && scrollOffset.isFinite && scrollOffset > 0 ? scrollOffset : null,
      chapterName: chapterName,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ).toJson().map((k, v) => MapEntry(k, v as dynamic));

    if (_rowsCache != null) {
      _rowsCache![n.id] = entry;
      revision.value++;
      await _save();
      return;
    }
    final rows = await _rows();
    rows[n.id] = entry;
    revision.value++;
    await _save();
  }

  static Future<void> remove(Novel n) async {
    (await _rows()).remove(n.id);
    await _save();
    revision.value++;
  }


  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async => {
    ...(await _rows()),
  };

  static Future<void> syncApply(String id, Map<String, dynamic>? data) async {
    final rows = await _rows();
    if (data == null) {
      rows.remove(id);
    } else {
      rows[id] = data;
    }
    await _save();
    revision.value++;
  }
}

abstract final class NovelSourcesPrefs {
  static const _pinnedKey = 'novel.pinned';
  static const _langKey = 'novel.lang';

  static final pinned = ValueNotifier<Set<String>>(const {});
  static final selectedLang = ValueNotifier<String>('All');
  static final Listenable changes = Listenable.merge([pinned, selectedLang]);
  static bool _loaded = false;

  static Future<void> ensureLoaded() async {
    if (!_loaded) await reload();
  }

  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    await ensureLoaded();
    return {
      'prefs': {
        'pinned': pinned.value.toList()..sort(),
        'lang': selectedLang.value,
      },
    };
  }

  static Future<void> syncApply(String k, Map<String, dynamic>? data) async {
    if (k != 'prefs' || data == null) return;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    final rawPinned = data['pinned'];
    if (rawPinned is List) {
      final next = rawPinned.map((e) => '$e').where((e) => e.isNotEmpty).toSet();
      pinned.value = next;
      await prefs.setStringList(_pinnedKey, next.toList());
    }
    final rawLang = data['lang'];
    if (rawLang is String && rawLang.isNotEmpty) {
      selectedLang.value = rawLang;
      await prefs.setString(_langKey, rawLang);
    }
  }

  static Future<void> reload() async {
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_pinnedKey) ?? const [];
    pinned.value = list.toSet();
    selectedLang.value = prefs.getString(_langKey) ?? 'All';
  }

  static bool isPinned(String sourceKey) => pinned.value.contains(sourceKey);

  static Future<void> togglePin(String sourceKey) async {
    _loaded = true;
    final next = {...pinned.value};
    if (!next.add(sourceKey)) next.remove(sourceKey);
    pinned.value = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_pinnedKey, next.toList());
  }

  static Future<void> setLang(String lang) async {
    _loaded = true;
    selectedLang.value = lang;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_langKey, lang);
  }
}

enum NovelReaderTheme {
  midnight('Midnight'),
  obsidian('Obsidian'),
  dusk('Dusk'),
  forest('Forest'),
  sepia('Sepia'),
  paper('Paper');

  const NovelReaderTheme(this.label);
  final String label;
}

enum NovelFontFamily {
  system('Sans', null),
  serif('Serif', 'Georgia'),
  mono('Mono', 'monospace');

  const NovelFontFamily(this.label, this.cssName);
  final String label;
  final String? cssName;
}

@immutable
class NovelReaderSettings {
  const NovelReaderSettings({
    this.fontSize = 18.0,
    this.lineHeight = 1.68,
    this.paragraphSpacing = 14.0,
    this.horizontalPadding = 22.0,
    this.maxWidth = 820.0,
    this.theme = NovelReaderTheme.midnight,
    this.fontFamily = NovelFontFamily.system,
    this.justifyText = false,
    this.volumeKeyTurn = false,
    this.tapToScroll = true,
    this.pageTurnAnimation = true,
    this.keepScreenAwake = true,
    this.showProgressBar = true,
    this.brightness = 1.0,
    this.autoScrollSpeed = 36.0,
  });

  final double fontSize;
  final double lineHeight;
  final double paragraphSpacing;
  final double horizontalPadding;
  final double maxWidth;
  final NovelReaderTheme theme;
  final NovelFontFamily fontFamily;
  final bool justifyText;
  final bool volumeKeyTurn;
  final bool tapToScroll;
  final bool pageTurnAnimation;
  final bool keepScreenAwake;
  final bool showProgressBar;
  final double brightness;
  final double autoScrollSpeed;

  Color get backgroundColor => switch (theme) {
    NovelReaderTheme.midnight => const Color(0xFF0A0E17),
    NovelReaderTheme.obsidian => const Color(0xFF000000),
    NovelReaderTheme.dusk => const Color(0xFF181A20),
    NovelReaderTheme.forest => const Color(0xFF0D1914),
    NovelReaderTheme.sepia => const Color(0xFFF4ECD8),
    NovelReaderTheme.paper => const Color(0xFFFAFAFA),
  };

  Color get textColor => switch (theme) {
    NovelReaderTheme.midnight => const Color(0xFFE6EAF2),
    NovelReaderTheme.obsidian => const Color(0xFFD9DCE2),
    NovelReaderTheme.dusk => const Color(0xFFD6DBE4),
    NovelReaderTheme.forest => const Color(0xFFD2E3D7),
    NovelReaderTheme.sepia => const Color(0xFF3E3022),
    NovelReaderTheme.paper => const Color(0xFF1F2329),
  };

  Color get mutedColor => switch (theme) {
    NovelReaderTheme.midnight => const Color(0xFF8B95A7),
    NovelReaderTheme.obsidian => const Color(0xFF7D8596),
    NovelReaderTheme.dusk => const Color(0xFF8991A3),
    NovelReaderTheme.forest => const Color(0xFF7C9C89),
    NovelReaderTheme.sepia => const Color(0xFF7A6A56),
    NovelReaderTheme.paper => const Color(0xFF6B7280),
  };

  NovelReaderSettings copyWith({
    double? fontSize,
    double? lineHeight,
    double? paragraphSpacing,
    double? horizontalPadding,
    double? maxWidth,
    NovelReaderTheme? theme,
    NovelFontFamily? fontFamily,
    bool? justifyText,
    bool? volumeKeyTurn,
    bool? tapToScroll,
    bool? pageTurnAnimation,
    bool? keepScreenAwake,
    bool? showProgressBar,
    double? brightness,
    double? autoScrollSpeed,
  }) => NovelReaderSettings(
    fontSize: (fontSize ?? this.fontSize).clamp(13.0, 30.0),
    lineHeight: (lineHeight ?? this.lineHeight).clamp(1.25, 2.25),
    paragraphSpacing: (paragraphSpacing ?? this.paragraphSpacing).clamp(6.0, 32.0),
    horizontalPadding: (horizontalPadding ?? this.horizontalPadding).clamp(12.0, 64.0),
    maxWidth: (maxWidth ?? this.maxWidth).clamp(540.0, 1080.0),
    theme: theme ?? this.theme,
    fontFamily: fontFamily ?? this.fontFamily,
    justifyText: justifyText ?? this.justifyText,
    volumeKeyTurn: volumeKeyTurn ?? this.volumeKeyTurn,
    tapToScroll: tapToScroll ?? this.tapToScroll,
    pageTurnAnimation: pageTurnAnimation ?? this.pageTurnAnimation,
    keepScreenAwake: keepScreenAwake ?? this.keepScreenAwake,
    showProgressBar: showProgressBar ?? this.showProgressBar,
    brightness: (brightness ?? this.brightness).clamp(0.35, 1.0),
    autoScrollSpeed: (autoScrollSpeed ?? this.autoScrollSpeed).clamp(10.0, 120.0),
  );

  Map<String, Object?> toJson() => {
    'fontSize': fontSize,
    'lineHeight': lineHeight,
    'paragraphSpacing': paragraphSpacing,
    'horizontalPadding': horizontalPadding,
    'maxWidth': maxWidth,
    'theme': theme.name,
    'fontFamily': fontFamily.name,
    'justifyText': justifyText,
    'volumeKeyTurn': volumeKeyTurn,
    'tapToScroll': tapToScroll,
    'pageTurnAnimation': pageTurnAnimation,
    'keepScreenAwake': keepScreenAwake,
    'showProgressBar': showProgressBar,
    'brightness': brightness,
    'autoScrollSpeed': autoScrollSpeed,
  };

  static NovelReaderSettings fromJson(Object? j) {
    if (j is! Map) return const NovelReaderSettings();
    final themeName = '${j['theme'] ?? ''}';
    final theme = NovelReaderTheme.values.where((t) => t.name == themeName).firstOrNull ?? NovelReaderTheme.midnight;
    final fontName = '${j['fontFamily'] ?? ''}';
    final fontFamily = NovelFontFamily.values.where((f) => f.name == fontName).firstOrNull ?? NovelFontFamily.system;
    return NovelReaderSettings(
      fontSize: ((j['fontSize'] as num?)?.toDouble() ?? 18.0).clamp(13.0, 30.0),
      lineHeight: ((j['lineHeight'] as num?)?.toDouble() ?? 1.68).clamp(1.25, 2.25),
      paragraphSpacing: ((j['paragraphSpacing'] as num?)?.toDouble() ?? 14.0).clamp(6.0, 32.0),
      horizontalPadding: ((j['horizontalPadding'] as num?)?.toDouble() ?? 22.0).clamp(12.0, 64.0),
      maxWidth: ((j['maxWidth'] as num?)?.toDouble() ?? 820.0).clamp(540.0, 1080.0),
      theme: theme,
      fontFamily: fontFamily,
      justifyText: j['justifyText'] == true,
      volumeKeyTurn: j['volumeKeyTurn'] == true,
      tapToScroll: j['tapToScroll'] != false,
      pageTurnAnimation: j['pageTurnAnimation'] != false,
      keepScreenAwake: j['keepScreenAwake'] != false,
      showProgressBar: j['showProgressBar'] != false,
      brightness: ((j['brightness'] as num?)?.toDouble() ?? 1.0).clamp(0.35, 1.0),
      autoScrollSpeed: ((j['autoScrollSpeed'] as num?)?.toDouble() ?? 36.0).clamp(10.0, 120.0),
    );
  }

  static Future<void> reset() => save(const NovelReaderSettings());

  static const _key = 'novel.reader.settings';
  static final current = ValueNotifier(const NovelReaderSettings());

  static Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) {
      current.value = const NovelReaderSettings();
      return;
    }
    try {
      current.value = fromJson(jsonDecode(raw));
    } catch (_) {
      current.value = const NovelReaderSettings();
    }
  }

  static Future<void> save(NovelReaderSettings next) async {
    current.value = next;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(next.toJson()));
  }
}
