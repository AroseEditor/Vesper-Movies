
import 'dart:convert';

import 'package:html/dom.dart';

import '../../../models/manga/manga.dart';
import '../../../models/manga/manga_chapter.dart';
import 'manga_site.dart';
import 'selector_site.dart';

class TanstackComic extends SelectorSite {
  TanstackComic(super.name, super.base, super.lang, {super.nsfw})
      : super(
          listUrls: {'Latest': (p) => '$base/series?page=$p'},
          searchUrl: (q, p) => '$base/series?searchTerm=${Uri.encodeQueryComponent(q)}&page=$p',
          seriesLink: RegExp('^${RegExp.escape(base)}/series/[^/?#]+/?\$'),
          rows: 'a[href*="/chapter-"]',
          images: 'img[data-reader-page-image]',
        );

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final page = await text(m.url);
    final d = parseHtml(page);
    final at = page.indexOf('initialChapters:');
    final end = page.indexOf('totalChapterCount', at < 0 ? 0 : at);
    if (at < 0 || end < 0) return (manga: details(d, m), chapters: chaptersFrom(d.querySelectorAll(rows), m.url));
    final stream = page.substring(at, end);
    final series = m.url.endsWith('/') ? m.url.substring(0, m.url.length - 1) : m.url;
    final chapters = <MangaChapter>[];
    for (final c in stream.split(r',$R[')) {
      final slug = RegExp(r'slug:"(chapter-[^"]+)"').firstMatch(c)?.group(1);
      if (slug == null) continue;
      if (c.contains('isLocked:!0') || c.contains('isPermanentlyLocked:!0')) continue;
      final n = double.tryParse(RegExp(r'number:([\d.]+)').firstMatch(c)?.group(1) ?? '');
      final own = RegExp(r'title:"((?:[^"\\]|\\.)*)"').firstMatch(c)?.group(1)?.trim();
      chapters.add(chapter(
        link: '$series/$slug',
        title: n == null ? slug : 'Chapter ${n == n.roundToDouble() ? n.toInt() : n}',
        number: n,
        name: own == null || own.isEmpty ? null : own,
      ));
    }
    return (manga: details(d, m), chapters: chapters);
  }
}

String nextFlight(String html) {
  final out = StringBuffer();
  for (final m in RegExp(r'self\.__next_f\.push\(\[1,"((?:[^"\\]|\\.)*)"\]\)').allMatches(html)) {
    try {
      out.write(json.decode('"${m.group(1)}"'));
    } catch (_) {}
  }
  return out.toString();
}

String? balancedJson(String s, String key, [int from = 0]) {
  final at = s.indexOf(key, from);
  if (at < 0) return null;
  var i = at + key.length;
  while (i < s.length && s[i] == ' ') {
    i++;
  }
  if (i >= s.length || (s[i] != '[' && s[i] != '{')) return null;
  var depth = 0;
  var inString = false;
  for (var j = i; j < s.length; j++) {
    final c = s[j];
    if (inString) {
      if (c == r'\') {
        j++;
      } else if (c == '"') {
        inString = false;
      }
      continue;
    }
    if (c == '"') {
      inString = true;
    } else if (c == '[' || c == '{') {
      depth++;
    } else if (c == ']' || c == '}') {
      depth--;
      if (depth == 0) return s.substring(i, j + 1);
    }
  }
  return null;
}

class RscComic extends SelectorSite {
  RscComic(super.name, super.base, super.lang, {super.nsfw})
      : super(
          listUrls: {'Latest': (p) => '$base/series?page=$p'},
          searchUrl: (q, p) => '$base/series?q=${Uri.encodeQueryComponent(q)}&page=$p',
          seriesLink: RegExp('^${RegExp.escape(base)}/series/comic/[^/?#]+/?\$'),
          rows: 'a[href*="/chapter/"]',
          images: 'img',
          dropQuery: true,
        );

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final first = await text(m.url);
    final d = parseHtml(first);
    var stream = nextFlight(first);
    final s = json.decode(balancedJson(stream, '"series":') ?? '{}') as Map;
    final slug = '${s['slug'] ?? m.url.split('/series/comic/').last.split('/').first}';
    final total = int.tryParse(RegExp(r'"totalPages":(\d+)').firstMatch(stream)?.group(1) ?? '') ?? 1;
    final chapters = <MangaChapter>[];
    for (var p = 1; p <= total && p <= 40; p++) {
      if (p > 1) stream = nextFlight(await text('${m.url}${m.url.contains('?') ? '&' : '?'}page=$p'));
      for (final c in (json.decode(balancedJson(stream, '"chapters":') ?? '[]') as List).cast<Map>()) {
        if (c['isLocked'] == true) continue;
        final n = (c['number'] as num?)?.toDouble();
        if (n == null) continue;
        final label = n == n.roundToDouble() ? '${n.toInt()}' : '$n';
        final own = '${c['title'] ?? ''}'.trim();
        chapters.add(chapter(link: '$base/series/comic/$slug/chapter/$label', title: 'Chapter $label', number: n, name: own.isEmpty ? null : own));
      }
    }
    final full = details(d, m);
    return (
      manga: manga(
        link: m.url,
        title: '${s['title'] ?? full.title}',
        cover: full.coverNormal,
        synopsis: s['description'] is String ? clean(parseHtml(s['description'] as String).body?.text) : full.synopsis,
      ),
      chapters: chapters,
    );
  }

  @override
  Future<List<String>> pages(String link) async {
    final raw = balancedJson(nextFlight(await text(link)), '"pages":');
    if (raw == null) return const [];
    return [
      for (final p in (json.decode(raw) as List).cast<Map>())
        if ('${p['imageUrl'] ?? ''}'.trim().isNotEmpty) abs('${p['imageUrl']}'.trim()),
    ];
  }
}

class QiManga extends SelectorSite {
  QiManga()
      : super(
          'Qi Manga',
          'https://qimanga.com',
          'en',
          listUrls: {'Latest': (p) => 'https://qimanga.com/browse?page=$p'},
          searchUrl: (q, p) => 'https://qimanga.com/browse?search=${Uri.encodeQueryComponent(q)}&page=$p',
          seriesLink: RegExp(r'^https://qimanga\.com/series/[^/?#]+$'),
          rows: 'a[href*="/chapter-"]',
          images: 'img.r-page-img',
          titleSel: 'h1.series-title, h1',
        );

  @override
  Future<({Manga manga, List<MangaChapter> chapters})> series(Manga m) async {
    final d = await doc(m.url);
    final slug = m.url.split('/series/').last.split('/').first;
    final chapters = <MangaChapter>[];
    for (var p = 1, total = 1; p <= total && p <= 60; p++) {
      final j = await jsonOf('https://api.qimanga.com/api/v1/series/$slug/chapters?page=$p', headers: const {'Origin': 'https://qimanga.com', 'Referer': 'https://qimanga.com/'});
      total = (j['totalPages'] as num?)?.toInt() ?? 1;
      for (final c in (j['data'] as List? ?? const []).cast<Map>()) {
        if (c['requiresPurchase'] == true) continue;
        final n = (c['number'] as num?)?.toDouble();
        final own = '${c['title'] ?? ''}'.trim();
        chapters.add(chapter(link: '$base/series/$slug/${c['slug']}', title: n == null ? own : 'Chapter ${n == n.roundToDouble() ? n.toInt() : n}', number: n, name: own.isEmpty || n == null ? null : own));
      }
    }
    if (chapters.isEmpty) return (manga: details(d, m), chapters: chaptersFrom(d.querySelectorAll(rows), m.url));
    return (manga: details(d, m), chapters: chapters);
  }
}

class LivewireComic extends SelectorSite {
  LivewireComic(super.name, super.base, super.lang, {super.nsfw})
      : super(
          listUrls: {'Latest': (p) => '$base/latest?page=$p'},
          searchUrl: (q, p) => '$base/search?title=${Uri.encodeQueryComponent(q)}&page=$p',
          seriesLink: RegExp('^${RegExp.escape(base)}/series/[^/?#]+\$'),
          rows: 'a[href*="/read/"]',
          images: '#no-such-thing',
        );

  static final _button = RegExp(r'start reading|latest chapter|continue reading|first chapter|read now', caseSensitive: false);

  @override
  List<MangaChapter> chaptersFrom(List<Element> rowsFound, String from) => [
        for (final c in super.chaptersFrom([for (final r in rowsFound) if (!_button.hasMatch('${r.attributes['aria-label'] ?? ''} ${clean(r.text)}')) r], from))
          chapter(
            link: c.url,
            title: c.number == null ? c.rawName.replaceAll(RegExp(r'\s*\d+\s*(mos?|w|d|h|m|yrs?|y)\s+ago.*$'), '') : 'Chapter ${c.number == c.number!.roundToDouble() ? c.number!.toInt() : c.number}',
            number: c.number,
          ),
      ];

  @override
  Future<List<String>> pages(String link) async {
    final page = await text(link);
    final m = RegExp(r"canRead:\s*true,\s*pages:\s*JSON\.parse\('(.*?)'\)", dotAll: true).firstMatch(page);
    if (m == null) throw const SiteError('This chapter is locked on the site');
    return [
      for (final p in RegExp(r'\\u0022path\\u0022:\\u0022(.*?)\\u0022').allMatches(m.group(1)!)) p.group(1)!.replaceAll(r'\\\/', '/').replaceAll(r'\/', '/'),
    ];
  }
}
