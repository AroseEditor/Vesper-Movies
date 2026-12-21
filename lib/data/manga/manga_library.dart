import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/manga/manga.dart';
import '../../models/manga/manga_chapter.dart';
import '../../services/manga/manga_service.dart';

final mangaService = MangaService();

extension MangaArt on Manga {
  String? get cover => coverNormal ?? coverSmall;
  String? get thumb => coverSmall ?? coverNormal;
}

extension ChapterLabel on MangaChapter {
  String get shortNumber {
    final n = number;
    if (n == null) return '';
    return n == n.roundToDouble() ? n.toInt().toString() : n.toString();
  }

  String get label => number == null ? (name ?? rawName) : 'Chapter $shortNumber';

  String? get subtitle {
    final t = name?.trim();
    if (t == null || t.isEmpty || t == label) return null;
    return t;
  }
}

final _volumeWord = RegExp(r'(?:^|[^a-z])(?:volume|vol|season)\.?\s*\d+(?:\.\d+)?', caseSensitive: false);
final _numberWord = RegExp(
    r'(?:^|[^a-z])(?:chapter|chap|ch|episode|ep|page|part|act|lesson|round|stage|step|phase|night|quest|issue|no)\.?\s*[#:\-]?\s*(\d+(?:\.\d+)?)|#\s*(\d+(?:\.\d+)?)',
    caseSensitive: false);
final _anyNumber = RegExp(r'\d+(?:\.\d+)?');
final _leadingNumber = RegExp(r'^\s*(\d+(?:\.\d+)?)');

double? chapterNumber(MangaChapter c) {
  if (c.number != null) return c.number;
  for (final s in [c.rawName, ?c.name]) {
    final t = s.replaceAll(_volumeWord, ' ');
    final m = _numberWord.firstMatch(t);
    var n = m == null ? null : (m.group(1) ?? m.group(2));
    if (n == null) {
      final all = _anyNumber.allMatches(t).toList();
      n = all.length == 1 ? all.single.group(0) : _leadingNumber.firstMatch(t)?.group(1);
    }
    final v = n == null ? null : double.tryParse(n);
    if (v != null) return v;
  }
  return null;
}

List<MangaChapter> readingOrder(List<MangaChapter> chapters) {
  var l = [...chapters];
  if (l.length < 2) return l;
  var nums = [for (final c in l) chapterNumber(c)];
  var up = 0, down = 0;
  double? last;
  for (final n in nums) {
    if (n == null) continue;
    if (last != null && n > last) up++;
    if (last != null && n < last) down++;
    last = n;
  }
  if (down > up) {
    l = l.reversed.toList();
    nums = nums.reversed.toList();
  }
  if (l.every((c) => c.number != null)) {
    final at = [for (var i = 0; i < l.length; i++) i]..sort((a, b) => l[a].number != l[b].number ? l[a].number!.compareTo(l[b].number!) : a - b);
    l = [for (final i in at) l[i]];
  }
  return l;
}

final _pictureNumbers = RegExp(r'\d+');

List<String> pageOrder(List<String> pages) {
  if (pages.length < 2) return pages;
  List<int> numbersIn(String url) {
    final path = Uri.tryParse(url)?.path ?? url;
    var file = path.substring(path.lastIndexOf('/') + 1);
    final dot = file.lastIndexOf('.');
    if (dot > 0) file = file.substring(0, dot);
    return [for (final m in _pictureNumbers.allMatches(file)) int.tryParse(m.group(0)!) ?? -1];
  }

  final names = [for (final p in pages) numbersIn(p)];
  final k = names.first.length;
  if (k == 0 || names.any((n) => n.length != k || n.contains(-1))) return pages;
  for (var at = k - 1; at >= 0; at--) {
    final nums = [for (final n in names) n[at]];
    final sorted = [...nums]..sort();
    var counts = true;
    for (var i = 1; i < sorted.length && counts; i++) {
      counts = sorted[i] == sorted[0] + i;
    }
    if (!counts) continue;
    final inOrder = [for (var i = 0; i < pages.length; i++) i]..sort((a, b) => nums[a] - nums[b]);
    return [for (final i in inOrder) pages[i]];
  }
  return pages;
}

class MangaFavorites {
  static const _key = 'manga.favorites';
  static final items = ValueNotifier<List<Manga>>(const []);
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return;
    try {
      items.value = (jsonDecode(raw) as List).map((j) => Manga.fromJson(Map<String, dynamic>.from(j as Map))).toList();
    } catch (_) {
    }
  }

  static Future<void> reload() async {
    _loaded = false;
    items.value = const [];
    await load();
  }

  static bool has(Manga m) => items.value.any((f) => f.id == m.id);

  static Future<void> toggle(Manga m) async {
    items.value = has(m) ? items.value.where((f) => f.id != m.id).toList() : [m, ...items.value];
    await _persist();
  }

  static Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(items.value.map((m) => m.toJson()).toList()));
  }


  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    await load();
    return {for (final m in items.value) m.id: Map<String, dynamic>.from(m.toJson())};
  }

  static Future<void> syncApply(String id, Map<String, dynamic>? data) async {
    await load();
    final rest = items.value.where((f) => f.id != id).toList();
    if (data != null) {
      try {
        rest.insert(0, Manga.fromJson(data));
      } catch (_) {}
    }
    items.value = rest;
    await _persist();
  }
}

class MangaProgress {
  const MangaProgress(this.manga, this.chapterIndex, this.page, this.chapterLabel);
  final Manga manga;
  final int chapterIndex;
  final int page;
  final String? chapterLabel;

  int indexIn(List<MangaChapter> order) {
    final want = chapterLabel?.trim() ?? '';
    bool named(MangaChapter c) => c.label == want || c.rawName.trim() == want || c.name?.trim() == want;
    final here = chapterIndex >= 0 && chapterIndex < order.length;
    if (want.isEmpty || (here && named(order[chapterIndex]))) return chapterIndex;
    final j = order.indexWhere(named);
    return j >= 0 ? j : chapterIndex;
  }

  static int _int(Map<String, dynamic> j, List<String> keys) {
    for (final k in keys) {
      final v = j[k];
      if (v is num) return v.toInt();
      if (v is String && int.tryParse(v) != null) return int.parse(v);
    }
    return 0;
  }

  static MangaProgress? tryParse(Map<String, dynamic> j) {
    try {
      final raw = j['manga'];
      final manga = Manga.fromJson(raw is Map ? Map<String, dynamic>.from(raw) : j);
      final label = j['chapterName'] ?? j['chapterTitle'] ?? j['lastChapter'];
      return MangaProgress(
        manga,
        _int(j, const ['chapterIndex', 'chapter', 'lastChapterIndex']),
        _int(j, const ['pageIndex', 'page', 'lastPage']),
        label is String ? label : null,
      );
    } catch (_) {
      return null;
    }
  }
}

class MangaHistory {
  static final revision = ValueNotifier(0);
  static const _syncKey = 'manga.history.synced';
  static Map<String, Map<String, dynamic>>? _synced;

  static Future<Map<String, Map<String, dynamic>>> _rows() async {
    if (_synced != null) return _synced!;
    final prefs = await SharedPreferences.getInstance();
    try {
      final raw = prefs.getString(_syncKey);
      _synced = raw == null
          ? {}
          : {for (final e in (jsonDecode(raw) as Map<String, dynamic>).entries) e.key: Map<String, dynamic>.from(e.value as Map)};
    } catch (_) {
      _synced = {};
    }
    return _synced!;
  }

  static void reload() {
    _synced = null;
    revision.value++;
  }

  static Future<void> _saveRows() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_syncKey, jsonEncode(_synced ?? const {}));
  }

  static Future<List<MangaProgress>> load() async {
    final synced = await _rows();
    final rows = await mangaService.getReadingHistory();
    final seen = <String>{};
    final newest = synced.entries.toList()..sort((a, b) => ((b.value['t'] as num?) ?? 0).compareTo((a.value['t'] as num?) ?? 0));
    return [
      for (final e in newest)
        if (MangaProgress.tryParse(e.value) case final p? when seen.add(p.manga.id)) p,
      for (final r in rows.map(MangaProgress.tryParse).nonNulls)
        if (seen.add(r.manga.id)) r,
    ];
  }


  static Future<Map<String, Map<String, dynamic>>> syncSnapshot() async {
    final synced = await _rows();
    final out = <String, Map<String, dynamic>>{...synced};
    for (final p in await load()) {
      out.putIfAbsent(p.manga.id, () => {
        'manga': p.manga.toJson(),
        'chapterIndex': p.chapterIndex,
        'pageIndex': p.page,
        'chapterName': p.chapterLabel,
        't': 0,
      });
    }
    return out;
  }

  static Future<void> syncApply(String id, Map<String, dynamic>? data) async {
    final synced = await _rows();
    if (data == null) {
      synced.remove(id);
      try {
        await mangaService.removeHistory(id);
      } catch (_) {}
    } else {
      synced[id] = data;
    }
    await _saveRows();
    revision.value++;
  }

  static Future<MangaProgress?> forManga(Manga m) async {
    for (final p in await load()) {
      if (p.manga.id == m.id) return p;
    }
    return null;
  }

  static Future<void> save(Manga m, int chapterIndex, int page, List<MangaChapter> chapters) async {
    await mangaService.saveProgress(m, chapterIndex, page, chapters);
    (await _rows())[m.id] = {
      'manga': m.toJson(),
      'chapterIndex': chapterIndex,
      'pageIndex': page,
      'chapterName': chapterIndex >= 0 && chapterIndex < chapters.length ? chapters[chapterIndex].label : null,
      't': DateTime.now().millisecondsSinceEpoch,
    };
    await _saveRows();
    revision.value++;
  }

  static Future<void> remove(Manga m) async {
    await mangaService.removeHistory(m.id);
    (await _rows()).remove(m.id);
    await _saveRows();
    revision.value++;
  }
}
